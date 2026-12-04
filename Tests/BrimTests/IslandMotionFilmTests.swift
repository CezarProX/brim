import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Films the island's transitions frame by frame on a real on-screen panel, through the window
/// server (so live glass is in the frames), by capturing this process's own windows: no Screen
/// Recording permission. Off unless `QS_MOTION_FILM` names an output directory. Each scene writes
/// `<scene>/f0000.png…` and `<scene>/times.txt` (seconds since the trigger, one per frame), which
/// `.context/tools/resample.py` turns into an even 60 fps sequence. It asserts nothing.
///
/// Scenes: open, close, bubble-open (a closed bubble clicked), content-swap (open island switches
/// from the song to the timer), closed-swap (the closed island hands the notch to the bubble's
/// activity). Fixtures: a song on the island, an agent in the left bubble, a timer in the right.
@MainActor
@Suite(.serialized)
struct IslandMotionFilmTests {
  private typealias WindowImage = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?

  private struct Player: NowPlayingProviding {
    func connect(_ source: NowPlayingSource) async throws {}
    func snapshot(_ source: NowPlayingSource) async throws -> NowPlayingSnapshot? {
      NowPlayingSnapshot(source: .music, title: "Midnight City", artist: "M83", album: "Hurry Up",
                         duration: 243, position: 96, isPlaying: true)
    }
    func perform(_ command: NowPlayingCommand, expected: NowPlayingSnapshot, token: NowPlayingActionToken) async throws {}
  }

  private static func artworkPNG() -> Data? {
    let image = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
      NSGradient(colors: [NSColor(red: 0.98, green: 0.55, blue: 0.35, alpha: 1),
                          NSColor(red: 0.25, green: 0.35, blue: 0.85, alpha: 1)])?.draw(in: rect, angle: 55)
      return true
    }
    return try? ImageEncoder.pngDataPreservingAlpha(from: image)
  }

  /// The reference films' backdrop: saturated blue with a pale dot pattern, so the glass's tint,
  /// blur and refraction all show.
  private static func backdropImage(_ size: CGSize) -> NSImage {
    if ProcessInfo.processInfo.environment["QS_MOTION_BACKDROP"] == "text" { return textBackdrop(size) }
    return NSImage(size: size, flipped: true) { rect in
      (ProcessInfo.processInfo.environment["QS_MOTION_BACKDROP"] == "white"
        ? NSColor.white : NSColor(red: 0.07, green: 0.04, blue: 0.82, alpha: 1)).setFill()
      rect.fill()
      NSColor(red: 0.85, green: 0.85, blue: 1, alpha: 0.9).setFill()
      var y: CGFloat = 0
      while y < rect.height {
        var x: CGFloat = 0
        // Wavy bands of dots, like the clouds behind the reference island.
        let band = sin(y / 23) > 0.2
        while x < rect.width {
          if band || Int(x + y) % 37 == 0 {
            NSBezierPath(ovalIn: CGRect(x: x, y: y + 4 * sin(x / 31), width: 2, height: 2)).fill()
          }
          x += 5
        }
        y += 5
      }
      return true
    }
  }

  /// A busy, high-contrast page of text, like a document or a web page behind the island.
  private static func textBackdrop(_ size: CGSize) -> NSImage {
    NSImage(size: size, flipped: true) { rect in
      NSColor.white.setFill()
      rect.fill()
      let words = "The quick brown fox jumps over the lazy dog while Brim keeps the island readable. "
      let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium),
                                                       .foregroundColor: NSColor.black]
      var y: CGFloat = 4
      while y < rect.height {
        (String(repeating: words, count: 8) as NSString).draw(at: CGPoint(x: -CGFloat(Int(y) % 40), y: y), withAttributes: attributes)
        y += 19
      }
      return true
    }
  }

  private func settings() -> AppSettings {
    AppSettings(defaults: UserDefaults(suiteName: "qs-motion-film-\(UUID().uuidString)")!)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["QS_MOTION_FILM"] != nil))
  func filmTransitions() async throws {
    let env = ProcessInfo.processInfo.environment
    let output = URL(fileURLWithPath: try #require(env["QS_MOTION_FILM"]))
    let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"))
    let capture = unsafeBitCast(symbol, to: WindowImage.self)
    let screen = try #require(NSScreen.screens.first)
    let style = IslandSurfaceStyle(rawValue: env["QS_MOTION_STYLE"] ?? "") ?? .dynamicGlass
    // The reference films show the floating pill; QS_MOTION_NOTCH=1 films the attached notch.
    let geometry = env["QS_MOTION_NOTCH"] == "1"
      ? ShellEnvironment.geometry(for: screen) : NotchGeometry.dynamicIsland(screenFrame: screen.frame)

    CodingAgentModel.shared.setSessionsForPreview([CodingAgentSession(
      tool: .claude, model: nil, state: .running("Bash"), steps: [], lastMessage: nil, outputTokens: 0,
      contextTokens: 0, turns: 1, started: nil, updated: .now)])
    defer { CodingAgentModel.shared.setSessionsForPreview([]) }
    let presentation = NotchPresentation()
    presentation.geometry = geometry
    let artwork = Self.artworkPNG()
    let music = NowPlayingModel(provider: Player(), enabledSources: [.music], artworkLoader: { _ in artwork }, stream: nil)
    await music.refreshNow()
    let timer = NativeTimerActivity(id: "fixture", title: "Focus", duration: 30 * 60,
                                    endDate: Date().addingTimeInterval(24 * 60 + 10), pausedRemaining: nil)
    // The timer can end and start again, for the bubble leaving and arriving outright.
    let timerLive = TimerSwitch()
    let timers = NativeTimerModel(probe: { timerLive.on ? timer : nil })
    await timers.refreshNow()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let view = NotchShelfView(
      presentation: presentation, store: ShelfStore(directory: directory), nowPlaying: music,
      calls: CallActivityModel(accessibilityTrusted: { false }), recording: ScreenRecordingModel(probe: { nil }),
      timers: timers, homeWidgets: HomeWidgetStore(widgets: [.media, .captures], persist: { _ in }),
      notifications: NotificationHUDModel(settings: settings()),
      glances: IslandGlanceModel(settings: settings()),
      // Glass as set on the development Mac (level 1, untinted, clarity 0.59).
      theme: IslandTheme(surface: style, glassLevel: 1, tinted: false,
                         clarity: Double(env["QS_MOTION_CLARITY"] ?? "") ?? 0.59),
      playingNext: PlayingNextModel(read: { _ in "" }, perform: { _ in "" }, fetchArtwork: { _ in nil }))

    let frame = geometry.hostingFrame
    // Both windows sit just above the desktop, under every app window, take no clicks and never come
    // forward, so filming never covers the screen. The glass samples the backdrop directly beneath
    // it, and the capture composites only these two windows, so occluding apps do not show.
    let desktop = Int(CGWindowLevelForKey(.desktopWindow))
    let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    let backdrop = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    backdrop.isReleasedWhenClosed = false
    backdrop.level = NSWindow.Level(rawValue: desktop + 1)
    backdrop.collectionBehavior = behavior
    backdrop.ignoresMouseEvents = true
    let backdropView = NSImageView(image: Self.backdropImage(frame.size))
    backdropView.imageScaling = .scaleAxesIndependently
    backdrop.contentView = backdropView
    backdrop.setFrame(frame, display: true)
    backdrop.orderBack(nil)
    defer { backdrop.close() }
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = NSWindow.Level(rawValue: desktop + 2)
    panel.collectionBehavior = behavior
    panel.ignoresMouseEvents = true
    panel.contentView = NSHostingView(rootView: view)
    panel.setFrame(frame, display: true)
    panel.order(.above, relativeTo: backdrop.windowNumber)
    defer { panel.close() }
    try await Task.sleep(for: .seconds(1.5))

    let primaryHeight = NSScreen.screens[0].frame.height
    // Only the island's region: the open card and its bubbles, plus a margin. Smaller grabs run faster.
    let width = min(frame.width, 1200)
    let height = min(frame.height, 320)
    let rect = CGRect(x: frame.midX - width / 2, y: primaryHeight - frame.maxY, width: width, height: height)
    // A CFArray of window IDs stored as pointer-sized values, front to back, as CGWindowListCreateImageFromArray takes them.
    var windowIDs: [UnsafeRawPointer?] = [panel.windowNumber, backdrop.windowNumber].map { UnsafeRawPointer(bitPattern: $0) }
    let windowArray = try #require(CFArrayCreate(nil, &windowIDs, windowIDs.count, nil))

    // QS_MOTION_SCENES=open,close,... films only those scenes (the others still run, unfilmed), so a
    // run's raw captures stay small.
    let only = env["QS_MOTION_SCENES"].map { Set($0.split(separator: ",").map(String.init)) }
    // QS_MOTION_PACING=1 captures nothing and logs the panel's display-link ticks per scene instead
    // (pacing.txt), so the measured frame pacing is the app's, not the capture loop's.
    let ticker = FilmTicker()
    let link = panel.displayLink(target: ticker, selector: #selector(FilmTicker.tick(_:)))
    link.add(to: .main, forMode: .common)
    defer { link.invalidate() }
    var pacing: [String] = []
    func film(_ name: String, seconds: Double = 0.9, _ trigger: () async -> Void) async throws {
      // QS_MOTION_LAYERS=1: no capture; on every display-link tick, the window's material and filled
      // layers with their in-flight frames (IslandLayerProbe), to <scene>/layers.txt.
      if env["QS_MOTION_LAYERS"] != nil, only?.contains(name) ?? true, let root = panel.contentView?.layer {
        var lines: [String] = []
        let start = CACurrentMediaTime()
        lines.append(IslandLayerProbe.line(-0.001, IslandLayerProbe.materials(in: root)))
        ticker.onTick = {
          // The engine's own frame first (outline and each slot's share), then the layers it drew.
          let stage = presentation.stage.clock.frame.map { frame in
            String(format: "stage w%.0f h%.0f open%.2f ", frame.outline.size.width, frame.outline.size.height, frame.openness)
              + frame.opacity.map { "\($0.key)=" + String(format: "%.2f", $0.value) }.sorted().joined(separator: " ")
          } ?? "stage -"
          lines.append(IslandLayerProbe.line(CACurrentMediaTime() - start, IslandLayerProbe.materials(in: root))
            .replacingOccurrences(of: " | ", with: " | \(stage) || "))
        }
        await trigger()
        try await Task.sleep(for: .seconds(seconds))
        ticker.onTick = nil
        let folder = output.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(
          to: folder.appendingPathComponent("layers.txt"), atomically: true, encoding: .utf8)
        return
      }
      guard only?.contains(name) ?? true, env["QS_MOTION_PACING"] == nil else {
        ticker.stamps.removeAll()
        await trigger()
        try await Task.sleep(for: .seconds(seconds))
        pacing.append("\(name) \(ticker.summary)")
        return
      }
      let folder = output.appendingPathComponent(name)
      try? FileManager.default.removeItem(at: folder)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      // Frames stay in memory until the scene ends: encoding PNGs inside the loop starves the
      // animation being filmed.
      var frames: [(Double, CGImage)] = []
      func grab(_ t: Double) {
        guard let image = capture(rect, windowArray, 0)?.takeRetainedValue() else { return }
        frames.append((t, image))
      }
      grab(-0.001)
      let start = Date()
      await trigger()
      while Date().timeIntervalSince(start) < seconds {
        try await Task.sleep(for: .milliseconds(2))
        grab(Date().timeIntervalSince(start))
      }
      for (index, frame) in frames.enumerated() {
        let url = folder.appendingPathComponent(String(format: "f%04d.png", index))
        try NSBitmapImageRep(cgImage: frame.1).representation(using: .png, properties: [:])?.write(to: url)
      }
      let times = frames.map { String(format: "%.4f", $0.0) }.joined(separator: "\n")
      try times.write(to: folder.appendingPathComponent("times.txt"), atomically: true, encoding: .utf8)
    }

    // The controller's own call (NotchShelfController.setExpanded), so the film shows what ships.
    func setExpanded(_ expanded: Bool) {
      presentation.applyExpanded(expanded, reduceMotion: false)
    }

    // Warm-up: the first open builds every view once and stalls the main thread ~170 ms.
    setExpanded(true)
    try await Task.sleep(for: .seconds(1.2))
    setExpanded(false)
    try await Task.sleep(for: .seconds(1.2))
    try await film("open") { setExpanded(true) }
    try await film("close", seconds: 1.1) { setExpanded(false) }
    try await Task.sleep(for: .seconds(0.8))
    // A closed bubble clicked, as handleClick does it: pick its activity on the open spring, then open.
    let bubbled = try #require(presentation.bubbleActivity(.trailing))
    try await film("bubble-open") {
      withAnimation(NotchMotion.expansion(true, reduceMotion: false)) { presentation.showBubble(bubbled) }
      setExpanded(true)
    }
    try await film("close-from-bubble", seconds: 1.1) { setExpanded(false) }
    try await Task.sleep(for: .seconds(0.8))
    presentation.selectedActivity = nil
    try await Task.sleep(for: .seconds(0.5))
    setExpanded(true)
    try await Task.sleep(for: .seconds(1.2))
    // Open on the song, the timer chosen: the open island's content and its bubbles change.
    try await film("content-swap") {
      withAnimation(NotchMotion.layout(reduceMotion: false)) {
        presentation.navigate(to: .showing(.home))
        presentation.selectedActivity = .timer
        presentation.refreshBubbles()
      }
    }
    setExpanded(false)
    try await Task.sleep(for: .seconds(1.2))
    presentation.selectedActivity = nil
    try await Task.sleep(for: .seconds(0.5))
    // Closed: the timer in the bubble takes the island, the song goes to a bubble.
    try await film("closed-swap", seconds: 1.1) {
      withAnimation(NotchMotion.layout(reduceMotion: false)) { presentation.lead(with: .timer) }
    }
    try await Task.sleep(for: .seconds(0.6))
    withAnimation(NotchMotion.layout(reduceMotion: false)) { presentation.lead(with: .music) }
    try await Task.sleep(for: .seconds(1))
    // A bubble leaving outright (its timer ends), then arriving outright (a timer starts), as the
    // model publishes them: no animation of the caller's.
    try await film("bubble-leave", seconds: 1) {
      timerLive.on = false
      await timers.refreshNow()
    }
    try await Task.sleep(for: .seconds(0.5))
    try await film("bubble-arrive", seconds: 1) {
      timerLive.on = true
      await timers.refreshNow()
    }
    try await Task.sleep(for: .seconds(0.6))
    // Interrupted: the pointer leaves 120 ms into an open, and comes back mid-collapse.
    try await film("interrupt-close-in-open", seconds: 1.4) {
      setExpanded(true)
      // Not awaited here: the grab loop keeps filming while the interruption waits.
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(120))
        setExpanded(false)
      }
    }
    try await Task.sleep(for: .seconds(0.6))
    setExpanded(true)
    try await Task.sleep(for: .seconds(1.2))
    try await film("interrupt-reopen-in-collapse", seconds: 1.2) {
      setExpanded(false)
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(140))
        setExpanded(true)
      }
    }
    try await Task.sleep(for: .seconds(0.4))
    // A page with a scroll view: Home to Clipboard.
    try await film("page-clipboard", seconds: 1) {
      withAnimation(NotchMotion.layout(reduceMotion: false)) { presentation.navigate(to: .showing(.clipboard)) }
    }
    try await film("page-home", seconds: 1) {
      withAnimation(NotchMotion.layout(reduceMotion: false)) { presentation.navigate(to: .showing(.home)) }
    }
    setExpanded(false)
    try await Task.sleep(for: .seconds(1))
    if !pacing.isEmpty {
      try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
      try pacing.joined(separator: "\n").write(to: output.appendingPathComponent("pacing.txt"), atomically: true, encoding: .utf8)
    }
  }
}

/// Collects display-link timestamps for the pacing log.
@MainActor
private final class FilmTicker: NSObject {
  var stamps: [CFTimeInterval] = []
  var onTick: (() -> Void)?
  @objc func tick(_ link: CADisplayLink) {
    stamps.append(link.timestamp)
    onTick?()
  }

  /// Tick count, median and worst interval, and intervals over 1.5 times the median (dropped frames).
  var summary: String {
    let gaps = zip(stamps, stamps.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
    guard let worst = gaps.last else { return "no ticks" }
    let median = gaps[gaps.count / 2]
    let late = gaps.filter { $0 > median * 1.5 }.count
    return String(format: "ticks %d median %.1f ms worst %.1f ms late %d", stamps.count, median, worst, late)
  }
}

/// A flag the timer fixture's probe reads from any thread.
private final class TimerSwitch: @unchecked Sendable {
  private let lock = NSLock()
  private var value = true
  var on: Bool {
    get { lock.withLock { value } }
    set { lock.withLock { value = newValue } }
  }
}
