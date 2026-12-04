import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Offscreen renders of the chat banner and the download activity, for comparing with the
/// reference frames. PNGs go to <repo>/.context/renders/.
@MainActor
@Suite(.serialized)
struct MessagesBannerStatesRenderTests {
  static let backdrop = LinearGradient(
    colors: [Color(red: 0.05, green: 0.07, blue: 0.85), Color(red: 0.1, green: 0.12, blue: 0.75)],
    startPoint: .top, endPoint: .bottom)

  static func outputDir() throws -> URL {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".context/renders")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// Hosted render: text fields and materials need a real window.
  static func shoot<V: View>(_ view: V, size: CGSize, name: String) async throws {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).preferredColorScheme(.dark))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(800))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: try outputDir().appendingPathComponent("\(name).png"))
    #expect(png.count > 5_000)
  }

  /// The island's black body under the notch, sized like the shell sizes it.
  private func island<V: View>(_ card: V, height: CGFloat) -> some View {
    card
      .frame(width: NotificationCardMetrics.width, height: height, alignment: .top)
      .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30, style: .continuous))
  }

  private let sam = NotificationContent(
    bundleID: NotificationApps.messages, appName: "Messages", title: "Sam", body: "Done! See you at 10",
    date: Date())

  /// A sample picture drawn here (no assets copied from anywhere).
  private func samplePhoto() throws -> URL {
    let size = NSSize(width: 900, height: 600)
    let image = NSImage(size: size, flipped: false) { rect in
      NSGradient(colors: [NSColor(calibratedRed: 0.1, green: 0.6, blue: 0.85, alpha: 1),
                          NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.6, alpha: 1)])?.draw(in: rect, angle: -90)
      NSColor(calibratedRed: 0.98, green: 0.92, blue: 0.75, alpha: 1).setFill()
      NSBezierPath(rect: NSRect(x: 0, y: 0, width: rect.width, height: rect.height * 0.28)).fill()
      NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1).setFill()
      NSBezierPath(ovalIn: NSRect(x: 620, y: 380, width: 120, height: 120)).fill()
      return true
    }
    let tiff = try #require(image.tiffRepresentation)
    let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("brim-render-photo.png")
    try png.write(to: url)
    return url
  }

  /// Render-only levels for the recorder and the sent row (in the app they come from the microphone).
  private let levels: [Double] = (0..<70).map { (index: Int) -> Double in
    if index < 14 { return 0.05 }
    let wave: Double = abs(sin(Double(index) * 0.55))
    let dip: Double = index % 7 == 0 ? 0.4 : 1
    return 0.25 + 0.6 * wave * dip
  }

  @Test func messagesBannerStates() async throws {
    typealias M = NotificationCardMetrics
    let player = VoiceNotePlayer()
    let idleVoice = VoiceNoteRecorder(previewState: .idle, levels: [], elapsed: 0)
    let recording = VoiceNoteRecorder(previewState: .recording(since: Date()), levels: levels, elapsed: 2.2)
    let denied = VoiceNoteRecorder(previewState: .failed(.microphoneDenied), levels: [], elapsed: 0)
    let memo = VoiceNote(url: URL(fileURLWithPath: "/tmp/voice.m4a"), duration: 2.4, levels: levels)
    let photo = try samplePhoto()
    let beach = NotificationContent(
      bundleID: NotificationApps.messages, appName: "Messages", title: "Sam", body: "Beach day was perfect!")
    let whatsApp = NotificationContent(
      bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: "Mia Chen", body: "Running 5 min late")

    let left = VStack(spacing: 22) {
      island(NotificationCardView(content: sam, unread: 1, voice: idleVoice, player: player),
             height: M.height(M.Layout(replyBar: true)))
      island(NotificationCardView(content: sam, draft: .constant("Save me a spot!"), unread: 2, voice: idleVoice, player: player),
             height: M.height(M.Layout(replyBar: true)))
      island(NotificationCardView(content: sam, unread: 3, sent: .text("Save me a spot!"), voice: idleVoice, player: player),
             height: M.height(M.Layout(sent: .text("x"))))
      island(NotificationCardView(content: sam, unread: 3, voice: recording, player: player),
             height: M.height(M.Layout(replyBar: true)))
      island(NotificationCardView(content: sam, unread: 3, sent: .audio(memo), voice: idleVoice, player: player),
             height: M.height(M.Layout(sent: .audio(memo))))
      island(NotificationCardView(content: sam, unread: 3, voice: denied, player: player),
             height: M.height(M.Layout(replyBar: true)) + 14)
    }
    let right = VStack(spacing: 22) {
      island(NotificationCardView(content: beach, attachment: photo, voice: idleVoice, player: player),
             height: M.height(M.Layout(replyBar: true, attachmentChip: true)))
      island(NotificationCardView(content: beach, attachment: photo, photoOpen: true, voice: idleVoice, player: player),
             height: M.height(M.Layout(replyBar: true, attachmentChip: true, photoOpen: true)))
      island(NotificationCardView(content: whatsApp, unread: 2), height: M.height(M.Layout(replyBar: true)))
    }
    let sheet = HStack(alignment: .top, spacing: 28) { left; right }
      .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Self.backdrop)
    try await Self.shoot(sheet, size: CGSize(width: 2 * 372 + 3 * 28, height: 1080), name: "messages-banner-states")
  }

  /// The locked "Photo" row (no Full Disk Access) in English and Romanian, next to the unlocked chip.
  @Test func lockedPhotoStates() async throws {
    typealias M = NotificationCardMetrics
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let roBundle = try #require(Bundle(path: root.appendingPathComponent("Resources/ro.lproj").path))
    let idleVoice = VoiceNoteRecorder(previewState: .idle, levels: [], elapsed: 0)
    let player = VoiceNotePlayer()
    let photo = try samplePhoto()
    let pic = NotificationContent(
      bundleID: NotificationApps.messages, appName: "Messages", title: "Sam", body: "Attachment: 1 Image")
    let lockedHeight = M.height(M.Layout(replyBar: true, lockedPhoto: true))
    func locked() -> some View {
      island(NotificationCardView(content: pic, photoLocked: true, voice: idleVoice, player: player), height: lockedHeight)
    }
    let unlocked = island(
      NotificationCardView(content: pic, attachment: photo, voice: idleVoice, player: player),
      height: M.height(M.Layout(replyBar: true, attachmentChip: true)))
    let size = CGSize(width: 372 + 56, height: 3 * 200 + 2 * 22 + 56)
    func sheet(_ cards: some View) -> some View {
      cards.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Self.backdrop)
    }
    try await L10n.$bundle.withValue(roBundle) {
      try await Self.shoot(sheet(VStack(spacing: 22) { locked() }), size: CGSize(width: size.width, height: 260),
                           name: "messages-banner-locked-photo-ro")
    }
    try await Self.shoot(
      sheet(VStack(spacing: 22) { locked(); unlocked }), size: CGSize(width: size.width, height: 2 * 220 + 22 + 56),
      name: "messages-banner-locked-photo")
  }

  /// The download activity and the open Messages card through the real shell, on a notch and on the pill.
  @Test func throughTheShell() async throws {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    for floating in [false, true] {
      let downloads = DownloadProgressModel(folder: { nil })
      downloads.showPreview(DownloadSnapshot(name: "Sunset.jpg", bytes: 477_000, fraction: 0.77, secondsLeft: 1.6, count: 1))
      let prefs = AppSettings(defaults: UserDefaults(suiteName: "qs-parity-\(UUID().uuidString)")!)
      prefs.notificationHUDEnabled = true
      let notifications = NotificationHUDModel(settings: prefs)
      notifications.attachmentLookup = { _ in nil }
      for (name, open) in [("download", false), ("message", true)] {
        let presentation = NotchPresentation()
        presentation.navigate(to: .showing(.home))
        var geometry = floating
          ? NotchGeometry.dynamicIsland(screenFrame: screen)
          : NotchGeometry(screenFrame: screen, notchWidth: 184, notchHeight: 32)
        geometry.hudPlacement = .besideNotch
        presentation.geometry = geometry
        if open {
          notifications.ingest(sam)
          notifications.ingest(NotificationContent(
            bundleID: NotificationApps.messages, appName: "Messages", title: "Sam", body: "Come join us tomorrow!"))
          presentation.isExpanded = true
          presentation.expandedForNotification = true
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let view = NotchShelfView(
          presentation: presentation, store: ShelfStore(directory: directory),
          nowPlaying: NowPlayingModel(enabledSources: [], stream: nil),
          calls: CallActivityModel(accessibilityTrusted: { false }),
          recording: ScreenRecordingModel(probe: { nil }), timers: NativeTimerModel(probe: { nil }),
          extensions: ActivityCenter(calendar: CalendarActivityModel(), downloads: downloads),
          notifications: notifications,
          playingNext: PlayingNextModel(read: { _ in "" }, perform: { _ in "" }, fetchArtwork: { _ in nil }))
        let shell = view.padding(.top, geometry.topInset).frame(maxHeight: .infinity, alignment: .top)
          .background(Self.backdrop)
        try await Self.shoot(shell, size: CGSize(width: 740, height: open ? 240 : 90),
                             name: "shell-\(name)-\(floating ? "pill" : "notch")")
      }
      notifications.stop()
    }
  }

  @Test func downloadStates() async throws {
    func strip(_ snapshot: DownloadSnapshot) -> some View {
      DownloadCompactRow(snapshot: snapshot, notchWidth: 185)
        .frame(height: 32)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous))
    }
    let timed = DownloadSnapshot(name: "Sunset.jpg", bytes: 477_000, fraction: 0.77, secondsLeft: 1.6, count: 1)
    let slow = DownloadSnapshot(name: "Xcode.xip", bytes: 1_600_000_000, fraction: 0.38, secondsLeft: 245, count: 1)
    let noRate = DownloadSnapshot(name: "Sunset.jpg", bytes: 120_000, fraction: 0.19, secondsLeft: nil, count: 1)
    let noTotal = DownloadSnapshot(name: "a.zip", bytes: 48_000_000, fraction: nil, secondsLeft: nil, count: 1)
    let done = DownloadSnapshot(name: "Sunset.jpg", bytes: 620_000, fraction: 1, secondsLeft: nil, count: 1)

    let metrics = HUDMetrics(notchWidth: 185, closedHeight: 32)
    let landed = IslandFlash(
      title: "Sunset.jpg", symbol: "checkmark.circle", tint: .white, value: nil, until: .distantFuture,
      kind: .general, duration: 6, detail: DownloadLanding.detail(bytes: 620_000, folderName: "Downloads"),
      action: HUDAction(title: "Open", symbol: "arrow.up.forward.app") {},
      secondaryAction: HUDAction(title: "Show in Finder", symbol: "magnifyingglass") {}, shortTitle: "Downloaded")
    let cardSize = metrics.cardSize(for: landed)
    let landedCard = HUDMorphView(flash: landed, metrics: metrics, expanded: true)
      .background(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28).fill(.black)
        .frame(width: cardSize.width, height: cardSize.height))
      .frame(width: cardSize.width, height: cardSize.height, alignment: .top)
    let landedStrip = HUDStripView(flash: landed, metrics: metrics)
      .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous))

    let sheet = VStack(spacing: 18) {
      strip(timed)
      strip(slow)
      strip(noRate)
      strip(noTotal)
      strip(done)
      landedStrip
      landedCard
      DownloadActivityCard(snapshot: timed).frame(width: 360)
    }
    .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Self.backdrop)
    try await Self.shoot(sheet, size: CGSize(width: 640, height: 720), name: "download-states")
  }
}
