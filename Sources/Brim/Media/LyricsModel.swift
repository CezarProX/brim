import Combine
import Foundation

/// Lyrics for the track on the island: cache first, then LRCLIB, off the main thread.
@MainActor
final class LyricsModel: ObservableObject {
  static let shared = LyricsModel()

  enum State: Equatable {
    /// `unavailable`: the lyrics service could not be reached (offline, busy), which is not "none".
    case off, loading, ready(TimedLyrics), none, unavailable
    var lyrics: TimedLyrics? { if case .ready(let lyrics) = self { return lyrics } else { return nil } }
  }

  @Published private(set) var state: State = .off
  private let store: LyricsStore
  private let provider: LyricsProvider
  private var currentKey: String?
  private var currentQuery: LyricsProvider.Query?
  private var failedAt: Date?
  private var task: Task<Void, Never>?
  private var capTask: Task<Void, Never>?
  /// Waits before asking again when LRCLIB could not be reached (it often answers "busy").
  private let retryDelays: [TimeInterval]
  /// After a failure, a later publish of the same song asks again once this much time has passed.
  private let retryAfterFailure: TimeInterval
  /// The spinner never runs longer than this; a lookup still in flight can replace the message.
  private let loadingCap: TimeInterval

  init(store: LyricsStore = .standard, provider: LyricsProvider = .live, state: State = .off,
       retryDelays: [TimeInterval] = [3, 10, 30], retryAfterFailure: TimeInterval = 60,
       loadingCap: TimeInterval = 15) {
    self.store = store
    self.provider = provider
    self.state = state
    self.retryDelays = retryDelays
    self.retryAfterFailure = retryAfterFailure
    self.loadingCap = loadingCap
  }

  func sync(track: NowPlayingTrack?, enabled: Bool) {
    guard enabled, let track, !track.title.isEmpty else {
      task?.cancel()
      capTask?.cancel()
      currentKey = nil
      currentQuery = nil
      if state != .off { state = .off }
      return
    }
    let query = LyricsProvider.Query(title: track.title, artist: track.artist,
                                     album: track.album, duration: track.duration)
    let key = LyricsStore.key(title: query.title, artist: query.artist, album: query.album,
                              duration: query.duration)
    if key == currentKey {
      // The same song: ask again only when the service was unreachable a while ago.
      guard state == .unavailable, let failedAt, Date().timeIntervalSince(failedAt) >= retryAfterFailure
      else { return }
    }
    load(query, key: key)
  }

  /// The Retry button: asks again for the song whose lookup could not reach the service.
  func retry() {
    guard state == .unavailable, let currentQuery, let currentKey else { return }
    load(currentQuery, key: currentKey)
  }

  private func load(_ query: LyricsProvider.Query, key: String) {
    currentKey = key
    currentQuery = query
    failedAt = nil
    task?.cancel()
    capTask?.cancel()
    state = .loading
    let store = store, provider = provider, retryDelays = retryDelays, loadingCap = loadingCap
    capTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(loadingCap))
      guard !Task.isCancelled, let self, self.currentKey == key, self.state == .loading else { return }
      self.markUnavailable()
    }
    task = Task { [weak self] in
      let text: String?
      if let cached = await Self.cached(store, key: key) { text = cached.synced }
      else {
        var outcome = await provider.lookup(query)
        for delay in retryDelays where outcome == .failed {
          // Stop the spinner now; the back-off keeps trying quietly and can still show lyrics.
          if let self, self.currentKey == key, self.state == .loading { self.markUnavailable() }
          try? await Task.sleep(for: .seconds(delay))
          if Task.isCancelled { return }
          outcome = await provider.lookup(query)
        }
        if Task.isCancelled { return }
        // A lookup made before the player reported the length may have picked another recording,
        // so it is shown but not remembered; the real length gives a new key and a proper lookup.
        let remember = query.duration > 0
        switch outcome {
        case .found(let fetched):
          if remember { await Self.save(store, .init(synced: fetched, fetchedAt: .now), key: key) }
          text = fetched
        case .missing:
          if remember { await Self.save(store, .init(synced: nil, fetchedAt: .now), key: key) }
          text = nil
        case .failed:
          // Unreachable is not "no lyrics": nothing is cached, so a later publish or Retry asks again.
          guard let self, self.currentKey == key else { return }
          self.markUnavailable()
          return
        }
      }
      let parsed = await Self.parse(text)
      guard let self, !Task.isCancelled, self.currentKey == key else { return }
      self.capTask?.cancel()
      self.state = parsed?.isSynced == true ? .ready(parsed!) : .none
    }
  }

  private func markUnavailable() {
    if failedAt == nil { failedAt = Date() }
    if state != .unavailable { state = .unavailable }
  }

  // File reads, JSON and LRC parsing run off the main thread.
  nonisolated private static func cached(_ store: LyricsStore, key: String) async -> LyricsStore.Entry? {
    store.load(key: key)
  }

  nonisolated private static func save(_ store: LyricsStore, _ entry: LyricsStore.Entry, key: String) async {
    store.save(entry, key: key)
  }

  nonisolated private static func parse(_ text: String?) async -> TimedLyrics? {
    text.map(LRCParser.parse)
  }
}
