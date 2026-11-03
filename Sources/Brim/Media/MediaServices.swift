import Combine
import Foundation

/// One switchboard the integrator starts: it feeds the live visualizer and the lyrics
/// model from the shared Now Playing model and reacts to setting changes.
@MainActor
final class MediaServices {
  static let shared = MediaServices()
  private var cancellables: Set<AnyCancellable> = []
  private var started = false

  func start(nowPlaying: NowPlayingModel? = nil) {
    guard !started else { return }
    let nowPlaying = nowPlaying ?? .shared
    started = true
    // @Published sends in willSet: the property still holds the old song here, so use the sent one.
    nowPlaying.$track
      .sink { [weak self] track in self?.sync(nowPlaying, track: track) }
      .store(in: &cancellables)
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
      .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
      .sink { [weak self] _ in self?.sync(nowPlaying) }
      .store(in: &cancellables)
    // A private-window answer arriving after the song: take it back from lyrics and Discord.
    MediaVisibility.shared.changes
      .sink { [weak self] in self?.sync(nowPlaying) }
      .store(in: &cancellables)
    sync(nowPlaying)
  }

  func stop() {
    cancellables.removeAll()
    started = false
    LiveAudioMonitor.shared.stop()
  }

  /// Settings changes call this too (the Media section does after toggling).
  func sync(_ model: NowPlayingModel? = nil) {
    let nowPlaying = model ?? .shared
    sync(nowPlaying, track: nowPlaying.track)
  }

  private func sync(_ nowPlaying: NowPlayingModel, track raw: NowPlayingTrack?) {
    let settings = AppSettings.shared
    // The source allow-list and private browsing hide a song everywhere, not only in the island: what
    // they hide never reaches LRCLIB, Discord or the audio tap.
    MediaVisibility.shared.update(track: raw)
    let track = raw.flatMap { MediaVisibility.shared.allows($0) ? $0 : nil }
    // LRCLIB and Discord get the song only once its own private check has answered.
    let external = raw.flatMap { MediaVisibility.shared.allowsExternally($0) ? $0 : nil }
    LiveAudioMonitor.shared.update(
      bundleID: track?.snapshot.source.bundleID, isPlaying: track?.isPlaying == true,
      enabled: settings.liveVisualizerEnabled)
    LyricsModel.shared.sync(track: external, enabled: settings.lyricsEnabled)
    PlayingNextModel.shared.trackChanged(track)
    AudioQualityModel.shared.sync(track: track)
    DiscordPresence.shared.sync(track: external, settings: settings)
  }
}
