import Combine
import Foundation

/// Decides whether the current track may appear anywhere (island, menu bar, lyrics, Discord): the source
/// allow-list and private-window hiding. Browser inspection is slow, so it runs off the main thread and the
/// answer is cached; the synchronous `allows` never blocks. A browser song stays hidden until its check
/// answers, unless that browser's last answer was a normal window (the window rarely changes between songs).
/// When the cached answer changes, `changes` fires and the Now Playing model is nudged so views that call
/// `isInIsland()` re-evaluate.
@MainActor
final class MediaVisibility {
  static let shared = MediaVisibility()
  /// Fires when `allows` may answer differently for the current track.
  let changes = PassthroughSubject<Void, Never>()
  private var privateKey: String?
  /// The song the last check answered for.
  private var checkedKey: String?
  /// The browser last found playing in a normal window: its next song shows while that one is checked.
  private var publicSource: NowPlayingSource?
  private var checking = false
  /// A song that arrived while another was being checked; checked right after.
  private var queued: NowPlayingSnapshot?
  private var timer: Timer?
  private let probe: @Sendable (String) -> [BrowserWindowInfo]
  private let settings: AppSettings

  init(settings: AppSettings = .shared, probe: @escaping @Sendable (String) -> [BrowserWindowInfo] = { BrowserWindowProbe.windows(bundleID: $0) }) {
    self.settings = settings
    self.probe = probe
  }

  var isChecking: Bool { checking }

  func allows(_ track: NowPlayingTrack) -> Bool {
    let snapshot = track.snapshot
    guard MediaVisibilityRules.isSourceAllowed(bundleID: snapshot.source.bundleID, allowed: settings.mediaAllowedSources) else { return false }
    guard settings.mediaHidePrivateBrowsing, snapshot.source.isBrowser else { return true }
    let key = Self.key(snapshot)
    if privateKey == key { return false }
    return checkedKey == key || publicSource == snapshot.source
  }

  /// Call on every track change (MediaServices does). Starts a light re-check while a browser plays.
  func update(track: NowPlayingTrack?) { update(track: track, recheck: false) }

  private func update(track: NowPlayingTrack?, recheck: Bool) {
    guard settings.mediaHidePrivateBrowsing, let snapshot = track?.snapshot, snapshot.source.isBrowser else {
      timer?.invalidate(); timer = nil
      queued = nil
      if privateKey != nil || checkedKey != nil {
        privateKey = nil
        checkedKey = nil
        notify()
      }
      return
    }
    if timer == nil {
      timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.update(track: NowPlayingModel.shared.track, recheck: true) }
      }
    }
    if recheck || checkedKey != Self.key(snapshot) { check(snapshot) }
  }

  private func check(_ snapshot: NowPlayingSnapshot) {
    guard !checking else { queued = snapshot; return }
    checking = true
    let bundle = snapshot.source.bundleID, title = snapshot.title, key = Self.key(snapshot), source = snapshot.source
    let probe = self.probe
    Task.detached(priority: .utility) { [weak self] in
      let isPrivate = MediaVisibilityRules.isPrivateMedia(trackTitle: title, windows: probe(bundle))
      await self?.finishCheck(isPrivate: isPrivate, key: key, source: source)
    }
  }

  private func finishCheck(isPrivate: Bool, key: String, source: NowPlayingSource) {
    checking = false
    let nextPrivate: String? = isPrivate ? key : nil
    let nextPublic: NowPlayingSource? = isPrivate ? nil : source
    let changed = privateKey != nextPrivate || checkedKey != key || publicSource != nextPublic
    privateKey = nextPrivate
    checkedKey = key
    publicSource = nextPublic
    if changed { notify() }
    if let next = queued {
      queued = nil
      if Self.key(next) != key { check(next) }
    }
  }

  private func notify() {
    changes.send()
    NowPlayingModel.shared.objectWillChange.send()
  }

  private static func key(_ s: NowPlayingSnapshot) -> String { "\(s.source.rawValue)|\(s.title)" }
}
