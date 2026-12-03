import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Renders the redesigned floating player to `.context/renders/`: the three sizes, Playing Next and
/// lyrics, an Apple Music square cover and a YouTube Music (Chrome) 16:9 video cover, and two
/// in-between heights a two-finger resize passes through. Covers are generated, not real albums.
@MainActor
@Suite(.serialized)
struct LiquidPlayerRedesignRenderTests {
  private let us = "\u{1F}"

  private func playing(_ source: NowPlayingSource, art: CGSize, hue: Double) async throws -> NowPlayingModel {
    var value = NowPlayingSnapshot(
      source: source, title: source == .music ? "Blue Hour" : "Northbound (Official Video)",
      artist: source == .music ? "Nova Coast" : "Cold Arcade", album: "Harbour Lights", duration: 236, position: 61,
      isPlaying: true, artworkData: try png(busyArt(art, hue: hue)),
      isFavorite: source == .music ? false : nil, isShuffling: source == .music ? false : nil)
    if source == .music { value.repeatMode = .off }
    let model = NowPlayingModel(provider: Fixture(value: value), enabledSources: [source], stream: nil)
    await model.refreshNow()
    for _ in 0..<100 where model.track?.artwork == nil { try await Task.sleep(for: .milliseconds(20)) }
    return model
  }

  private func queueModel(for track: NowPlayingTrack?) async -> PlayingNextModel {
    let rows = ["Low Tide|Harbor Lights", "Paper Planes|The Quiet Hours", "Dunes|Golden Field", "Still Life|Vase & Vine",
                "Glass Garden|Mira Lane", "Afterglow|Sundial"]
    let output = rows.enumerated().map { i, row in
      let parts = row.split(separator: "|").map(String.init)
      return "\(i + 5)\(us)id\(i)\(us)\(parts[0])\(us)\(parts[1])\(us)180"
    }.joined(separator: "\n")
    let model = PlayingNextModel(read: { _ in output }, perform: { _ in "" }, fetchArtwork: { [self] id in
      try? png(busyArt(CGSize(width: 120, height: 120), hue: Double((id * 23) % 100) / 100))
    })
    model.refresh(for: track, force: true)
    try? await Task.sleep(for: .milliseconds(200))
    return model
  }

  private var volume: PlayerVolumeModel {
    PlayerVolumeModel(read: { .init(level: 0.55, muted: false) }, write: { _ in true }, unmute: { true })
  }

  @Test(arguments: [NowPlayingSource.music, .youtubeChrome])
  func everySizeRendersForTheSource(source: NowPlayingSource) async throws {
    let settings = AppSettings.shared
    let (lyricsWas, privateWas) = (settings.lyricsEnabled, settings.mediaHidePrivateBrowsing)
    settings.lyricsEnabled = true
    settings.mediaHidePrivateBrowsing = false
    defer { settings.lyricsEnabled = lyricsWas; settings.mediaHidePrivateBrowsing = privateWas }
    let cover = source == .music ? CGSize(width: 600, height: 600) : CGSize(width: 1280, height: 720)
    let model = try await playing(source, art: cover, hue: source == .music ? 0.58 : 0.02)
    #expect(model.visibleTrack?.artwork != nil, "the island's model gives the card its cover")
    let queue = await queueModel(for: model.track)
    let lyrics = LyricsModel(state: .ready(LRCParser.parse(
      "[00:50.00]Lights come on along the water\n[01:00.00]Hold the sky a little longer\n[01:05.00]Every window holds a little gold\n[01:10.00]We were never in a hurry")))
    let outputs = AudioOutputModel(provider: Outputs())
    await outputs.refreshNow()
    let tag = source == .music ? "music" : "youtube"
    let cases: [(String, CGFloat, LiquidPlayerPanel)] = [
      ("mini", LiquidPlayerPolicy.size(for: .mini).height, .cover),
      ("player", LiquidPlayerPolicy.size(for: .player).height, .cover),
      ("expanded", LiquidPlayerPolicy.size(for: .expanded).height, .cover),
      ("expanded-queue", LiquidPlayerPolicy.size(for: .expanded).height, .queue),
      ("expanded-lyrics", LiquidPlayerPolicy.size(for: .expanded).height, .lyrics),
      ("resize-120", 120, .cover),
      ("resize-430", 430, .cover),
    ]
    for (name, height, panel) in cases {
      let view = LiquidPlayerView(model: model, queue: queue, outputs: outputs, lyrics: lyrics,
                                  height: height, panel: panel, volume: volume)
      let size = CGSize(width: LiquidPlayerPolicy.width(forHeight: height), height: height)
      let bitmap = try await render(view, name: "floating-\(tag)-\(name)", card: size)
      // Transport glyphs are white: the lower part of every size has them, never clipped away.
      let lower = CGRect(x: 20, y: 20 + size.height * 0.45, width: size.width, height: size.height * 0.55)
      #expect(bright(bitmap, lower) > 20, "\(tag) \(name): controls draw in the lower part")
    }
  }

  // MARK: Helpers

  private func render<V: View>(_ content: V, name: String, card: CGSize) async throws -> NSBitmapImageRep {
    let size = CGSize(width: card.width + 40, height: card.height + 40)
    let backdrop = LinearGradient(colors: [Color(red: 0.1, green: 0.1, blue: 0.85), Color(red: 0.3, green: 0.3, blue: 0.95)],
                                  startPoint: .top, endPoint: .bottom)
    let host = NSHostingView(rootView: content.padding(20).frame(width: size.width, height: size.height, alignment: .topLeading)
      .background(backdrop).preferredColorScheme(.dark))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".context/renders")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: folder.appendingPathComponent("\(name).png"), options: .atomic)
    return bitmap
  }

  private func bright(_ bitmap: NSBitmapImageRep, _ area: CGRect) -> Int {
    let scale = CGFloat(bitmap.pixelsWide) / max(1, bitmap.size.width)
    var count = 0
    for y in stride(from: Int(area.minY * scale), to: min(bitmap.pixelsHigh, Int(area.maxY * scale)), by: 2) {
      for x in stride(from: Int(area.minX * scale), to: min(bitmap.pixelsWide, Int(area.maxX * scale)), by: 2) {
        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
        if c.redComponent > 0.85 && c.greenComponent > 0.85 && c.blueComponent > 0.85 { count += 1 }
      }
    }
    return count
  }

  /// Sea, sun and waves: enough detail to judge crop, feather and readability on.
  private func busyArt(_ size: CGSize, hue: Double) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      func color(_ h: Double, _ s: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(hue: CGFloat((h + 1).truncatingRemainder(dividingBy: 1)), saturation: s, brightness: b, alpha: a)
      }
      NSGradient(colors: [color(hue, 0.75, 0.85), color(hue + 0.08, 0.9, 0.3)])?.draw(in: rect, angle: -60)
      let f = min(rect.width, rect.height)
      for row in 0..<16 {
        let path = NSBezierPath()
        let y = rect.height * (0.05 + CGFloat(row) * 0.06)
        path.move(to: CGPoint(x: 0, y: y))
        for x in stride(from: CGFloat(0), through: rect.width, by: rect.width / 30) {
          path.line(to: CGPoint(x: x, y: y + sin(x / f * 16 + CGFloat(row)) * f * 0.02))
        }
        color(hue, 0.3, 0.95, 0.2).setStroke()
        path.lineWidth = f * 0.01
        path.stroke()
      }
      color(hue + 0.45, 0.8, 1, 0.95).setFill()
      NSBezierPath(ovalIn: CGRect(x: rect.width * 0.58, y: rect.height * 0.6, width: f * 0.24, height: f * 0.24)).fill()
      return true
    }
  }

  private func png(_ image: NSImage) throws -> Data {
    let tiff = try #require(image.tiffRepresentation)
    return try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
  }

  private actor Fixture: NowPlayingProviding {
    let value: NowPlayingSnapshot?
    init(value: NowPlayingSnapshot?) { self.value = value }
    func connect(_ source: NowPlayingSource) async throws {}
    func snapshot(_ source: NowPlayingSource) async throws -> NowPlayingSnapshot? { value }
    func perform(_ command: NowPlayingCommand, expected: NowPlayingSnapshot, token: NowPlayingActionToken) async throws {}
  }
}

private struct Outputs: AudioOutputProviding {
  func snapshot() async throws -> AudioOutputSnapshot {
    AudioOutputSnapshot(devices: [AudioOutputDevice(id: 3, name: "MacBook Pro Speakers", icon: "laptopcomputer")], selectedID: 3)
  }
  func select(_ id: UInt32) async throws -> AudioOutputSnapshot { try await snapshot() }
}
