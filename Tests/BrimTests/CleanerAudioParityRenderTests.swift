import AppKit
import SwiftUI
import Testing

@testable import Brim

/// The Cleaner overview and Audio Control inside the opened-widget frame, written to
/// `.context/renders/parity-*.png` to compare with the design reference frames.
@MainActor
@Suite(.serialized)
struct CleanerAudioParityRenderTests {
  private struct Frame<Content: View>: View {
    let tile: IslandWidgetTile
    @ViewBuilder var content: Content
    var body: some View {
      VStack(alignment: .leading, spacing: IslandSpace.s) {
        if !tile.drawsOwnHeader { header }
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }
      .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 20)
      .frame(width: IslandPageLayout.widgetsWidth, height: tile.openHeight)
      .background(Color.black, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
      .padding(24)
    }

    private var header: some View {
      HStack(spacing: 10) {
        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).foregroundStyle(IslandInk.primary)
          .frame(width: 26, height: 26).background(IslandFill.raised, in: Circle())
        IslandWidgetIcon(tile: tile, size: 22)
        Text(tile.title).font(IslandFont.title).foregroundStyle(IslandInk.primary)
        Spacer(minLength: 0)
      }
      .frame(height: 34)
    }
  }

  private static func url(_ name: String) throws -> URL {
    var root = URL(fileURLWithPath: #filePath)
    while root.pathComponents.count > 1,
      !FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path)
    {
      root.deleteLastPathComponent()
    }
    let folder = root.appendingPathComponent(".context/renders", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent(name)
  }

  @discardableResult
  private func render<V: View>(_ tile: IslandWidgetTile, _ name: String, @ViewBuilder _ content: () -> V) async throws -> NSBitmapImageRep {
    let size = CGSize(width: IslandPageLayout.widgetsWidth + 48, height: tile.openHeight + 48)
    let view = Frame(tile: tile, content: content)
      .frame(width: size.width, height: size.height)
      .background(Color(red: 0.08, green: 0.12, blue: 0.75))
      .preferredColorScheme(.dark)
    let host = NSHostingView(rootView: view)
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
    if let data = bitmap.representation(using: .png, properties: [:]) { try data.write(to: Self.url("parity-\(name).png")) }
    return bitmap
  }

  /// Pixels in `area` (points) whose colour is close to `target`.
  private func count(_ bitmap: NSBitmapImageRep, _ area: CGRect, where match: (NSColor) -> Bool) -> Int {
    let scale = CGFloat(bitmap.pixelsWide) / bitmap.size.width
    var hits = 0
    for y in stride(from: Int(area.minY * scale), to: min(bitmap.pixelsHigh, Int(area.maxY * scale)), by: 2) {
      for x in stride(from: Int(area.minX * scale), to: min(bitmap.pixelsWide, Int(area.maxX * scale)), by: 2) {
        if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), match(c) { hits += 1 }
      }
    }
    return hits
  }

  // MARK: Cleaner

  private func cleanerModel(_ storage: CleanerStorage) throws -> (URL, CleanerModel) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleaner-parity-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Library/Caches"), withIntermediateDirectories: true)
    let source = CleanerStorageSource(
      volume: { (storage.total, storage.available) }, appsBytes: { _ in storage.apps ?? 0 }, cachesBytes: { _ in storage.caches ?? 0 })
    let apps = ["Slack", "Spotify", "Figma"].map {
      InstalledApp(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app"), bundleID: "com.example.\($0)")
    }
    return (root, CleanerModel(home: root, apps: apps, trasher: { _ in }, storageSource: source, storageCache: CleanerStorageCache()))
  }

  @Test func cleanerOverview() async throws {
    let reference = CleanerStorage(total: 994_400_000_000, available: 66_900_000_000, apps: 12_000_000_000, caches: 8_200)
    let (root, model) = try cleanerModel(reference)
    defer { try? FileManager.default.removeItem(at: root) }
    let state = CleanerEnabledState(settings: DropletRender.isolatedSettings())
    state.enable()
    model.measureStorage()
    for _ in 0..<50 where model.isMeasuring { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.storage == reference)
    let bitmap = try await render(.cleaner, "cleaner-overview") { CleanerIslandView(model: model, settings: state, onBack: {}) }
    // The bar's leading columns are blue (apps) and orange (caches).
    let bar = CGRect(x: 24 + 28, y: 24 + 8 + 50, width: 40, height: 50)
    #expect(count(bitmap, bar) { $0.blueComponent > 0.7 && $0.redComponent < 0.4 } > 3, "apps column is blue")
    #expect(count(bitmap, bar) { $0.redComponent > 0.7 && $0.blueComponent < 0.4 } > 3, "caches column is orange")
  }

  @Test func cleanerOverviewWhileMeasuringAndAfterAMove() async throws {
    let (root, model) = try cleanerModel(CleanerStorage(total: 494_000_000_000, available: 210_400_000_000, apps: 38_600_000_000, caches: 2_350_000_000))
    defer { try? FileManager.default.removeItem(at: root) }
    let state = CleanerEnabledState(settings: DropletRender.isolatedSettings())
    try await render(.cleaner, "cleaner-firstrun") { CleanerIslandView(model: model, settings: state, onBack: {}) }
    state.enable()
    model.measureStorage()
    for _ in 0..<50 where model.isMeasuring { try await Task.sleep(for: .milliseconds(20)) }
    _ = model.drop(URL(fileURLWithPath: "/tmp/notes.txt"))
    try await render(.cleaner, "cleaner-overview-message") { CleanerIslandView(model: model, settings: state, onBack: {}) }
    let slow = CleanerStorageSource(
      volume: { (494_000_000_000, 210_400_000_000) },
      appsBytes: { _ in Thread.sleep(forTimeInterval: 5); return 0 }, cachesBytes: { _ in 0 })
    let measuring = CleanerModel(home: root, apps: [], trasher: { _ in }, storageSource: slow, storageCache: CleanerStorageCache())
    measuring.measureStorage()
    try await render(.cleaner, "cleaner-overview-measuring") { CleanerIslandView(model: measuring, settings: state, onBack: {}) }
  }

  // MARK: Audio

  @MainActor
  private final class Engine: AppVolumeApplying {
    var activeAppIDs: Set<String> { [] }
    func apply(appID: String, processes: [UInt32], gain: Float, outputUID: String?) throws {}
    func release(appID: String) {}
    func releaseAll() {}
    func defaultOutputChanged() {}
  }

  private struct Lister: AudioProcessListing {
    let ids: [String]
    func processes() -> [AudioProcessInfo] {
      ids.enumerated().map {
        AudioProcessInfo(objectID: UInt32($0.offset + 1), pid: Int32($0.offset + 100), bundleID: $0.element, isRunningOutput: true, isRunningInput: false)
      }
    }
  }

  private struct Devices: AudioDeviceListing {
    func devices() -> [AudioDeviceRef] {
      [AudioDeviceRef(id: 1, uid: "spk", name: "MacBook Pro Speakers", isOutput: true, isInput: false, isAirPlay: false, isBluetooth: false, isAggregate: false),
       AudioDeviceRef(id: 2, uid: "pods", name: "AirPods Pro", isOutput: true, isInput: true, isAirPlay: false, isBluetooth: true, isAggregate: false)]
    }
    func defaultDevice(input: Bool) -> AudioDeviceRef? { devices()[0] }
    func setDefault(_ device: AudioDeviceRef, input: Bool) -> Bool { true }
  }

  private func audioModel(boost: Bool, ids: [String]) -> AudioControlModel {
    let settings = AppSettings(defaults: UserDefaults(suiteName: "audio-parity-\(UUID().uuidString)")!)
    settings.audioAllowBoost = boost
    let names = ["com.apple.Music": "Music", "com.apple.FaceTime": "FaceTime", "com.apple.Safari": "Safari",
                 "com.apple.podcasts": "Podcasts", "com.apple.TV": "TV"]
    let model = AudioControlModel(lister: Lister(ids: ids), directory: Devices(), engine: Engine(), settings: settings,
                                  appName: { names[$0] ?? $0 })
    model.refresh()
    return model
  }

  @Test func audioLikeTheReference() async throws {
    let model = audioModel(boost: false, ids: ["com.apple.Music", "com.apple.FaceTime", "com.apple.Safari", "com.apple.podcasts"])
    model.setSlider("com.apple.Music", 0.38)
    model.setSlider("com.apple.Safari", 0.6)
    model.setSlider("com.apple.podcasts", 0.8)
    #expect(model.rows.count == 4)
    let bitmap = try await render(.audioControl, "audio-control") { AudioControlView(model: model, showsTitle: false, onBack: {}) }
    #expect(count(bitmap, CGRect(x: 60, y: 90, width: 440, height: 160)) { $0.redComponent > 0.18 && $0.redComponent < 0.35 } > 200,
            "the filled part of each pill is drawn")
  }

  @Test func audioUntouched() async throws {
    let four = audioModel(boost: false, ids: ["com.apple.Music", "com.apple.FaceTime", "com.apple.Safari", "com.apple.podcasts"])
    try await render(.audioControl, "audio-control-untouched") { AudioControlView(model: four, showsTitle: false, onBack: {}) }
    let two = audioModel(boost: false, ids: ["com.apple.Music", "com.apple.Safari"])
    try await render(.audioControl, "audio-control-untouched-two") { AudioControlView(model: two, showsTitle: false, onBack: {}) }
  }

  @Test func audioWithBoostMuteAndRouting() async throws {
    let model = audioModel(boost: true, ids: ["com.apple.Music", "com.apple.FaceTime", "com.apple.Safari", "com.apple.podcasts", "com.apple.TV"])
    model.setSlider("com.apple.Music", 0.35)
    model.setSlider("com.apple.FaceTime", 1.4)
    model.toggleMute("com.apple.Safari")
    model.setOutput("com.apple.podcasts", uid: "pods")
    model.setSlider("com.apple.podcasts", 0.8)
    try await render(.audioControl, "audio-control-boost") { AudioControlView(model: model, showsTitle: false, onBack: {}) }
  }
}
