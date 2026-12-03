import AppKit
import Testing

@testable import Brim

/// The floating card reads the island's `NowPlayingModel`. For YouTube Music that model keeps the cover
/// when a poll of the same song comes back without one; the card needs the very same image object,
/// since its cached blur is keyed on it.
@MainActor
@Suite(.serialized)
struct LiquidPlayerYouTubeTests {
  @Test(arguments: [NowPlayingSource.youtubeChrome, .youtubeApp])
  func aPollWithoutArtworkKeepsTheSameCoverObject(source: NowPlayingSource) async throws {
    let settings = AppSettings.shared
    let privateWas = settings.mediaHidePrivateBrowsing
    settings.mediaHidePrivateBrowsing = false
    defer { settings.mediaHidePrivateBrowsing = privateWas }
    let provider = Provider()
    let model = NowPlayingModel(provider: provider, enabledSources: [source], stream: nil)
    await provider.set(song(source, position: 30, artwork: try artwork()))
    await model.refreshNow()
    for _ in 0..<200 where model.visibleTrack?.artwork == nil { try await Task.sleep(for: .milliseconds(10)) }
    let cover = try #require(model.visibleTrack?.artwork)

    await provider.set(song(source, position: 34, artwork: nil))
    await model.refreshNow()
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.visibleTrack?.snapshot.position == 34, "the second poll landed")
    #expect(model.visibleTrack?.artwork === cover, "same cover object, so the card neither blanks nor rebuilds its blur")

    let track = try #require(model.visibleTrack)
    let controls = LiquidPlayerControls.visible(for: track.snapshot, lyricsEnabled: true)
    #expect(controls.queue && controls.lyrics && !controls.favorite && !controls.showsMore)
  }

  private func song(_ source: NowPlayingSource, position: TimeInterval, artwork: Data?) -> NowPlayingSnapshot {
    NowPlayingSnapshot(source: source, title: "Northbound", artist: "Cold Arcade", album: "", duration: 236,
                       position: position, isPlaying: true, artworkData: artwork)
  }

  private func artwork() throws -> Data {
    let context = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.85, green: 0.3, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
    let image = NSImage(cgImage: try #require(context.makeImage()), size: CGSize(width: 64, height: 36))
    return try ImageEncoder.pngDataPreservingAlpha(from: image)
  }

  private actor Provider: NowPlayingProviding {
    var value: NowPlayingSnapshot?
    func set(_ value: NowPlayingSnapshot?) { self.value = value }
    func connect(_ source: NowPlayingSource) async throws {}
    func snapshot(_ source: NowPlayingSource) async throws -> NowPlayingSnapshot? { value?.source == source ? value : nil }
    func perform(_ command: NowPlayingCommand, expected: NowPlayingSnapshot, token: NowPlayingActionToken) async throws {}
  }
}
