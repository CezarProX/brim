import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Renders the fullscreen split player offscreen to `.context/` so it can be looked at and compared.
/// Covers are macOS's own sample pictures (never committed), lyrics and queue are made up.
@MainActor
@Suite(.serialized, .enabled(if: FileManager.default.fileExists(atPath: "/Library/User Pictures/Animals/Penguin.heic"),
                             "needs macOS's sample pictures"))
struct LockSplitPlayerRenderTests {
  private struct NoOutputs: AudioOutputProviding {
    func snapshot() async throws -> AudioOutputSnapshot {
      AudioOutputSnapshot(devices: [
        AudioOutputDevice(id: 1, name: "MacBook Pro Speakers", icon: "speaker.wave.2.fill"),
        AudioOutputDevice(id: 2, name: "AirPods Pro", icon: "airpodspro"),
      ], selectedID: 1)
    }
    func select(_ id: UInt32) async throws -> AudioOutputSnapshot { try await snapshot() }
  }

  static let queueText = [
    "1\u{1F}a\u{1F}Hold the Line\u{1F}Aurora Fields\u{1F}201",
    "2\u{1F}b\u{1F}Paper Moons\u{1F}Aurora Fields\u{1F}188",
    "3\u{1F}c\u{1F}Blue Hour\u{1F}Kestrel\u{1F}242",
    "4\u{1F}d\u{1F}Slow Lanterns\u{1F}Kestrel\u{1F}215",
  ].joined(separator: "\n")

  private func cover(_ name: String = "Parrot") throws -> NSImage {
    let path = "/Library/User Pictures/Animals/\(name).heic"
    guard let image = NSImage(contentsOfFile: path) else { throw CoverMissing() }
    return image
  }
  private struct CoverMissing: Error {}

  private func track(cover: NSImage?, source: NowPlayingSource = .music) -> NowPlayingTrack {
    // YouTube Music reports no album and none of favorite, shuffle or repeat.
    let youtube = source == .youtubeApp
    var snapshot = NowPlayingSnapshot(source: source, title: "Blue Hour", artist: "Kestrel", album: youtube ? "" : "Long Light",
                                      duration: 214, position: 49, isPlaying: true,
                                      isFavorite: youtube ? nil : false, isShuffling: youtube ? nil : false)
    snapshot.repeatMode = youtube ? nil : .off
    return NowPlayingTrack(snapshot: snapshot, artwork: cover)
  }

  private static let lrc = """
  [00:30.00]<00:30.00>You <00:30.50>carry <00:31.10>the <00:31.40>moon <00:32.00>in <00:32.20>your <00:32.60>hands
  [00:35.00]<00:35.00>And <00:35.40>I <00:35.60>need <00:36.00>you <00:36.40>all <00:36.80>night
  [00:40.00]<00:40.00>Come <00:40.40>on <00:40.60>and <00:40.90>dance <00:41.30>with <00:41.60>me
  [00:45.00]<00:45.00>I'm <00:45.40>floating <00:46.00>over <00:46.50>the <00:46.80>city <00:47.40>lights
  [00:50.00]<00:50.00>I <00:50.30>believe <00:50.80>that <00:51.00>you're <00:51.30>for <00:51.60>me <00:52.00>and <00:52.30>I <00:52.50>feel <00:52.90>it <00:53.20>in <00:53.40>our <00:53.80>energy
  [00:56.00]<00:56.00>I <00:56.30>see <00:56.60>us <00:56.90>written <00:57.40>in <00:57.60>the <00:57.80>stars
  [01:01.00]<01:01.00>We <01:01.30>can <01:01.60>do <01:01.90>it <01:02.20>so <01:02.50>let's <01:02.90>go
  [01:06.00]<01:06.00>Hold <01:06.40>the <01:06.60>sky <01:06.90>a <01:07.10>little <01:07.50>longer
  """

  private func outputDir() throws -> URL {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".context")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func shoot<V: View>(_ view: V, size: CGSize, name: String) async throws {
    let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(900))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: try outputDir().appendingPathComponent("\(name).png"))
    #expect(png.count > 5_000)
  }

  private func scene(cover: NSImage?, panel: LockSplitPanel = .lyrics, queue: Bool, depth: ClockDepthCutout?, depthOn: Bool,
                     source: NowPlayingSource = .music) async -> LockSplitPlayerScene {
    let lyrics = LyricsModel(state: .ready(LRCParser.parse(Self.lrc)))
    let queueModel = PlayingNextModel(read: { _ in queue ? Self.queueText : "" }, perform: { _ in "" })
    let t = track(cover: cover, source: source)
    queueModel.refresh(for: t, force: true)
    let outputs = AudioOutputModel(provider: NoOutputs(), pollingInterval: .seconds(3600))
    outputs.refresh()
    let model = ClockDepthModel()
    model.inject(depth, key: t.songKey + (cover == nil ? "·" : "#"))
    let motion = MotionArtModel()
    motion.inject(nil)
    try? await Task.sleep(for: .milliseconds(400))
    return LockSplitPlayerScene(
      info: LockMediaInfo(track: t), actions: LockCardActions(), now: Date(timeIntervalSince1970: 1_760_000_000),
      fixedTime: 51.2, motionArtEnabled: true, clockDepthEnabled: depthOn, lyrics: lyrics, queue: queueModel,
      outputs: outputs, depth: model, motion: motion, initialPanel: panel)
  }

  private let size = CGSize(width: 1512, height: 982)

  @Test(arguments: ["Penguin", "Owl", "Parrot"])
  func lyricsWithClockDepth(name: String) async throws {
    let image = try cover(name)
    let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let cutout = ClockDepthRenderer.cutout(from: cg)
    let layout = LockSplitLayout(size: size)
    let share = cutout?.visibleShare(of: layout.depthClock, in: layout.artwork.size)
    // Only renders: what Vision finds in an OS picture can change with the OS, so no outcome is asserted.
    // Penguin shows the clock behind the subject; Owl (no subject found) and Parrot (the subject hides the
    // clock) show the scene without it.
    _ = share
    let view = await scene(cover: image, queue: true, depth: cutout, depthOn: true)
    try await shoot(view, size: size, name: "split-player-depth-\(name.lowercased())")
  }

  @Test func queuePanel() async throws {
    let view = await scene(cover: try cover(), panel: .queue, queue: true, depth: nil, depthOn: false)
    try await shoot(view, size: size, name: "split-player-queue")
  }

  @Test func noQueueHidesTheToggle() async throws {
    let view = await scene(cover: try cover(), queue: false, depth: nil, depthOn: false, source: .spotify)
    try await shoot(view, size: size, name: "split-player-no-queue")
  }

  @Test func youTubeMusicTrackHidesWhatItCannotDo() async throws {
    let view = await scene(cover: try cover("Penguin"), queue: true, depth: nil, depthOn: false, source: .youtubeApp)
    try await shoot(view, size: size, name: "split-player-youtube-music")
  }

  @Test func outputPanel() async throws {
    let view = await scene(cover: try cover(), panel: .output, queue: true, depth: nil, depthOn: false)
    try await shoot(view, size: size, name: "split-player-output")
  }
}
