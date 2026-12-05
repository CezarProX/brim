import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Renders the Lock Screen split player with the filmer's own song (cover, title and lyrics from the
/// local demo kit, never committed) for the promo video. Only runs when `BRIM_PROMO_LOCK` names a PNG path.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BRIM_PROMO_LOCK"] != nil))
struct LockSplitPromoRenderTests {
  private struct Outputs: AudioOutputProviding {
    func snapshot() async throws -> AudioOutputSnapshot {
      AudioOutputSnapshot(devices: [AudioOutputDevice(id: 1, name: "MacBook Pro Speakers", icon: "speaker.wave.2.fill")], selectedID: 1)
    }
    func select(_ id: UInt32) async throws -> AudioOutputSnapshot { try await snapshot() }
  }

  @Test func promoLockScreen() async throws {
    let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["BRIM_PROMO_LOCK"]))
    let song = try #require(DemoSamples.songs.first)
    let cover = try #require(DemoSamples.cover(for: song, size: 1200).flatMap(NSImage.init(data:)))
    let lrc = (try? String(contentsOf: DemoSamples.kit.appendingPathComponent("lyrics.lrc"), encoding: .utf8)) ?? ""
    var snapshot = NowPlayingSnapshot(source: .music, title: song.title, artist: song.artist, album: song.album,
                                      duration: song.duration, position: 62, isPlaying: true, isFavorite: false, isShuffling: false)
    snapshot.repeatMode = .off
    let track = NowPlayingTrack(snapshot: snapshot, artwork: cover)
    let lyrics = LyricsModel(state: lrc.isEmpty ? .none : .ready(LRCParser.parse(lrc)))
    let queue = PlayingNextModel(read: { _ in "" }, perform: { _ in "" })
    queue.refresh(for: track, force: true)
    let outputs = AudioOutputModel(provider: Outputs(), pollingInterval: .seconds(3600))
    outputs.refresh()
    let depth = ClockDepthModel()
    depth.inject(nil, key: track.songKey + "#")
    let motion = MotionArtModel()
    motion.inject(nil)
    try? await Task.sleep(for: .milliseconds(400))
    let scene = LockSplitPlayerScene(
      info: LockMediaInfo(track: track), actions: LockCardActions(), now: Date(timeIntervalSince1970: 1_765_029_000),
      fixedTime: 63.0, motionArtEnabled: true, clockDepthEnabled: false, lyrics: lyrics, queue: queue,
      outputs: outputs, depth: depth, motion: motion, initialPanel: .lyrics)
    let size = CGSize(width: 1512, height: 982)
    let host = NSHostingView(rootView: scene.preferredColorScheme(.dark))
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
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: out)
  }
}
