import AppKit
import Foundation
import Testing

@testable import Brim

/// The capture pipeline's failure paths: hung requests, missing folders, off-screen selections.
@MainActor
struct CaptureReliabilityTests {
  /// A request that ignores cancellation and answers far too late (a ScreenCaptureKit call that
  /// hangs) must not hold the caller past the deadline.
  @Test func deadlineReturnsEvenWhenTheRequestIgnoresCancellation() async {
    let started = Date()
    await #expect(throws: AsyncDeadline.TimedOut.self) {
      try await AsyncDeadline.run(seconds: 0.1) { () async throws -> Int in
        // A detached sleep is not cancelled with the caller: this answers after 5 s regardless.
        await Task.detached { try? await Task.sleep(nanoseconds: 5_000_000_000) }.value
        return 1
      }
    }
    // Well before the request answers (with room for a busy main actor while suites run in parallel).
    #expect(Date().timeIntervalSince(started) < 3)
  }

  @Test func deadlinePassesThroughAnswersAndErrors() async throws {
    let value = try await AsyncDeadline.run(seconds: 5) { 42 }
    #expect(value == 42)
    struct Failure: Error {}
    await #expect(throws: Failure.self) {
      try await AsyncDeadline.run(seconds: 5) { () async throws -> Int in throw Failure() }
    }
  }

  /// Dragging past the screen edge (onto a second display) stops the selection at the edge.
  @Test func newSelectionStaysOnItsScreen() {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
    let rect = OverlayController.creationRect(from: CGPoint(x: 800, y: 100), to: CGPoint(x: 1400, y: -50), within: bounds)
    #expect(rect == CGRect(x: 800, y: 0, width: 200, height: 100))
    let inside = OverlayController.creationRect(from: CGPoint(x: 300, y: 400), to: CGPoint(x: 100, y: 200), within: bounds)
    #expect(inside == CGRect(x: 100, y: 200, width: 200, height: 200))
  }

  /// A stray click outside an annotated selection keeps the work; a real drag still starts over.
  @Test func strayClickKeepsAnnotatedSelection() throws {
    let screen = try #require(NSScreen.screens.first)
    let overlay = OverlayController.shared
    defer { overlay.dismiss() }
    let session = EditorSession()
    session.addAnnotation(Annotation(tool: .rectangle, rect: CGRect(x: 5, y: 5, width: 20, height: 20)))
    overlay.activeScreen = screen
    overlay.selectionRect = CGRect(x: 100, y: 100, width: 200, height: 150)
    overlay.session = session
    overlay.handleMouseDown(screen: screen, point: CGPoint(x: 20, y: 20))
    overlay.handleMouseUp(screen: screen, point: CGPoint(x: 21, y: 20))
    #expect(overlay.session === session)
    #expect(overlay.selectionRect == CGRect(x: 100, y: 100, width: 200, height: 150))

    overlay.handleMouseDown(screen: screen, point: CGPoint(x: 20, y: 20))
    overlay.handleMouseDragged(screen: screen, point: CGPoint(x: 60, y: 50))
    #expect(overlay.session == nil)
    if case .creating(let start) = overlay.dragMode { #expect(start == CGPoint(x: 20, y: 20)) } else { Issue.record("not creating") }
  }

  /// A crop clamped to the image reports the size actually cropped instead of being stretched.
  @Test func clampedCropKeepsItsRealSize() throws {
    let context = try #require(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let frozen = NSImage(cgImage: try #require(context.makeImage()), size: CGSize(width: 100, height: 50))
    let inside = try #require(ImageCropper.crop(frozen, toPointsRect: CGRect(x: 10, y: 10, width: 40, height: 20)))
    #expect(inside.size == CGSize(width: 40, height: 20))
    let past = try #require(ImageCropper.crop(frozen, toPointsRect: CGRect(x: 80, y: 10, width: 60, height: 20)))
    #expect(past.size == CGSize(width: 20, height: 20))
    #expect(ImageEncoder.pixelSize(of: past) == CGSize(width: 40, height: 40))
  }

  /// Switching PNG/JPEG in the Save panel swaps the extension and keeps a typed name.
  @Test func formatSwitchKeepsTheTypedName() {
    #expect(SaveFormatAccessory.fileName("Invoice bug.png", baseName: "Shot", format: .jpg) == "Invoice bug.jpg")
    #expect(SaveFormatAccessory.fileName("Invoice bug.JPEG", baseName: "Shot", format: .png) == "Invoice bug.png")
    #expect(SaveFormatAccessory.fileName("v1.2 notes", baseName: "Shot", format: .png) == "v1.2 notes.png")
    #expect(SaveFormatAccessory.fileName(" ", baseName: "Shot", format: .jpg) == "Shot.jpg")
  }

  /// A big capture gets time to upload on a slow link; a small one keeps the old 30 s.
  @Test func uploadTimeoutGrowsWithThePayload() {
    #expect(Uploader.resourceTimeout(payloadBytes: 0) == 30)
    #expect(Uploader.resourceTimeout(payloadBytes: 20_000_000) == 230)
  }

  /// History keeps the newest 500 entries, clears per kind, and survives a reopen.
  @Test func historyIsBoundedAndClearsPerKind() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("QS-History-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = HistoryStore(fileURL: file)
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    for index in 0..<(HistoryStore.maxEntries + 5) {
      store.add(HistoryEntry(date: start.addingTimeInterval(Double(index)), kind: .save, pixelSize: "\(index)"))
    }
    store.add(HistoryEntry(date: start.addingTimeInterval(10_000), kind: .upload, pixelSize: "up"))
    #expect(store.entries().count == HistoryStore.maxEntries)
    #expect(store.entries().first?.pixelSize == "up")
    #expect(store.entries(kinds: [.save]).last?.pixelSize == "6")
    store.clear(kinds: HistoryWindowController.kinds(shownFor: .save))
    #expect(store.entries().map(\.kind) == [.upload])
    store.flush()
    #expect(HistoryStore(fileURL: file).entries().map(\.pixelSize) == ["up"])
  }

  @Test func saveFolderMustExist() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QS-Save-\(UUID().uuidString)")
    #expect(!SaveFolder.isAvailable(folder))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(SaveFolder.isAvailable(folder))
    let file = folder.appendingPathComponent("file.txt")
    try Data("x".utf8).write(to: file)
    #expect(!SaveFolder.isAvailable(file))
  }

  /// The copied capture's TIFF is built from its PNG when a paste asks, at the capture's point
  /// size, so a Retina copy pastes at its real size and no decoded bitmap is held meanwhile.
  @Test func lazyTIFFKeepsPixelsAndPointSize() throws {
    let context = try #require(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    let png = try ImageEncoder.pngDataPreservingAlpha(from: try #require(context.makeImage()))
    let provider = LazyTIFFProvider(png: png, pointSize: NSSize(width: 100, height: 50))
    let item = NSPasteboardItem()
    provider.pasteboard(nil, item: item, provideDataForType: .tiff)
    let data = try #require(item.data(forType: .tiff))
    let tiff = try #require(NSBitmapImageRep(data: data))
    #expect(tiff.pixelsWide == 200 && tiff.pixelsHigh == 100)
    #expect(tiff.size == NSSize(width: 100, height: 50))
  }
}
