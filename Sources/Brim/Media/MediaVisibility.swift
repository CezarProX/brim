import Combine
import Foundation

/// Decides whether the current track may appear anywhere (island, menu bar, lyrics, Discord): the source
/// allow-list and private-window hiding. Browser inspection is slow, so it runs off the main thread and the
/// answer is cached; the synchronous `allows` never blocks. A browser song stays hidden until its check
/// answers, unless that browser's last answer was a normal window (the window rarely changes between songs).
/// What leaves the Mac (Discord, LRCLIB) asks `allowsExternally`, which always waits for the song's own answer.
/// A check that cannot answer within `checkTimeout` counts as "not private"; each browser is checked on its
/// own, so a hung one never holds back another's song. When the cached answer changes, `changes` fires and
/// the Now Playing model is nudged so views that call `isInIsland()` re-evaluate.
@MainActor
final class MediaVisibility {
  static let shared = MediaVisibility()
  /// Fires when `allows` may answer differently for the current track.
  let changes = PassthroughSubject<Void, Never>()
  /// The browser song being shown now; answers for any other song only update `publicSources`.
  private var currentKey: String?
  private var privateKey: String?
  /// The song the last check answered for (or whose check ran out of time).
  private var checkedKey: String?
  /// Browsers last found playing in a normal window: their next song shows in the island while it is checked.
  private var publicSources: Set<NowPlayingSource> = []
  /// The song each browser is being probed for: one probe per browser at a time.
  private var pending: [NowPlayingSource: String] = [:]
  /// A song that arrived while its browser was being probed; checked right after.
  private var queued: [NowPlayingSource: NowPlayingSnapshot] = [:]
  private var deadline: Task<Void, Never>?
  private var timer: Timer?
  private let probe: @Sendable (String) -> [BrowserWindowInfo]
  private let settings: AppSettings
  private let checkTimeout: Duration

  init(settings: AppSettings = .shared, checkTimeout: Duration = .seconds(3),
       probe: @escaping @Sendable (String) -> [BrowserWindowInfo] = { BrowserWindowProbe.windows(bundleID: $0) }) {
    self.settings = settings
    self.checkTimeout = checkTimeout
    self.probe = probe
  }

  var isChecking: Bool { !pending.isEmpty }

  func allows(_ track: NowPlayingTrack) -> Bool {
    let snapshot = track.snapshot
    guard MediaVisibilityRules.isSourceAllowed(bundleID: snapshot.source.bundleID, allowed: settings.mediaAllowedSources) else { return false }
    guard settings.mediaHidePrivateBrowsing, snapshot.source.isBrowser else { return true }
    let key = Self.key(snapshot)
    if privateKey == key { return false }
    return checkedKey == key || publicSources.contains(snapshot.source)
  }

  /// For surfaces that send the song off the Mac: no "same browser as before" shortcut, so a song from a
  /// new private window never leaves before its own check answers.
  func allowsExternally(_ track: NowPlayingTrack) -> Bool {
    guard allows(track) else { return false }
    let snapshot = track.snapshot
    guard settings.mediaHidePrivateBrowsing, snapshot.source.isBrowser else { return true }
    return checkedKey == Self.key(snapshot)
  }

  /// Call on every track change (MediaServices does). Starts a light re-check while a browser plays.
  func update(track: NowPlayingTrack?) { update(track: track, recheck: false) }

  private func update(track: NowPlayingTrack?, recheck: Bool) {
    guard settings.mediaHidePrivateBrowsing, let snapshot = track?.snapshot, snapshot.source.isBrowser else {
      timer?.invalidate(); timer = nil
      deadline?.cancel(); deadline = nil
      queued.removeAll()
      currentKey = nil
      if privateKey != nil || checkedKey != nil {
        privateKey = nil
        checkedKey = nil
        // Not inside the caller's track change: `changes` subscribers read the model, which still holds
        // the old song while `$track` is sending.
        Task { @MainActor [weak self] in self?.notify() }
      }
      return
    }
    if timer == nil {
      timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.update(track: NowPlayingModel.shared.track, recheck: true) }
      }
    }
    let key = Self.key(snapshot)
    if key != currentKey {
      currentKey = key
      startDeadline(for: key)
    }
    if recheck || checkedKey != key { check(snapshot) }
  }

  /// Past the deadline a song whose check has not answered counts as checked and not private. A later
  /// answer still applies, so a slow "private" hides it again.
  private func startDeadline(for key: String) {
    deadline?.cancel()
    let timeout = checkTimeout
    deadline = Task { @MainActor [weak self] in
      try? await Task.sleep(for: timeout)
      guard !Task.isCancelled, let self, self.currentKey == key, self.checkedKey != key, self.privateKey != key else { return }
      self.checkedKey = key
      self.notify()
    }
  }

  private func check(_ snapshot: NowPlayingSnapshot) {
    let bundle = snapshot.source.bundleID, title = snapshot.title, key = Self.key(snapshot), source = snapshot.source
    if let inFlight = pending[source] {
      if inFlight != key { queued[source] = snapshot }
      return
    }
    pending[source] = key
    let probe = self.probe
    Task.detached(priority: .utility) { [weak self] in
      let isPrivate = MediaVisibilityRules.isPrivateMedia(trackTitle: title, windows: probe(bundle))
      await self?.finishCheck(isPrivate: isPrivate, key: key, source: source)
    }
  }

  private func finishCheck(isPrivate: Bool, key: String, source: NowPlayingSource) {
    pending[source] = nil
    var changed = isPrivate ? publicSources.remove(source) != nil : publicSources.insert(source).inserted
    if key == currentKey {
      let nextPrivate: String? = isPrivate ? key : nil
      changed = changed || privateKey != nextPrivate || checkedKey != key
      privateKey = nextPrivate
      checkedKey = key
    }
    if changed { notify() }
    if let next = queued.removeValue(forKey: source), Self.key(next) == currentKey { check(next) }
  }

  private func notify() {
    changes.send()
    NowPlayingModel.shared.objectWillChange.send()
  }

  private static func key(_ s: NowPlayingSnapshot) -> String { "\(s.source.rawValue)|\(s.title)" }
}
