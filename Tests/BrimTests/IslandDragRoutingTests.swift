import AppKit
import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import Brim

/// Where a file dragged toward the island goes: a widget that takes drops keeps it (the Cleaner's
/// "Drop an app to uninstall", Remove Background), otherwise the quick-action tiles, with an
/// Uninstall tile when an app is in the drag.
@MainActor
struct IslandDragRoutingTests {
  private let app = URL(fileURLWithPath: "/Applications/Example.app")
  private let photo = URL(fileURLWithPath: "/Users/me/Desktop/photo.png")

  @Test func onlyDropWidgetsKeepTheDrag() {
    #expect(IslandWidgetTile.cleaner.acceptsFileDrops)
    #expect(IslandWidgetTile.removeBackground.acceptsFileDrops)
    #expect(!IslandWidgetTile.calendar.acceptsFileDrops)
  }

  @Test func openCleanerKeepsTheDrag() {
    #expect(IslandDragRouting.route(open: true, openWidget: .cleaner, remembered: nil, dragged: [app]) == .widget)
    #expect(IslandDragRouting.route(open: true, openWidget: .removeBackground, remembered: nil, dragged: [photo]) == .widget)
  }

  /// The user opened the Cleaner, then went to Finder (the island closed when the click landed
  /// there): dragging back to the notch reopens it on the Cleaner, not on the tiles.
  @Test func closedIslandReopensOnARememberedDropWidget() {
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: .cleaner, dragged: [app]) == .widget)
  }

  /// A drop widget keeps only what it can take: an app for the Cleaner, an image for Remove
  /// Background. A PNG dragged while the Cleaner was the last page still gets the tiles.
  @Test func dropWidgetKeepsOnlyWhatItTakes() {
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: .cleaner, dragged: [photo]) == .tiles(uninstall: false))
    #expect(IslandDragRouting.route(open: true, openWidget: .cleaner, remembered: nil, dragged: [photo]) == .tiles(uninstall: false))
    #expect(IslandDragRouting.route(open: true, openWidget: .removeBackground, remembered: nil, dragged: [app]) == .tiles(uninstall: true))
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: .removeBackground, dragged: [photo]) == .widget)
    #expect(IslandDragRouting.route(open: true, openWidget: .cleaner, remembered: nil, dragged: []) == .tiles(uninstall: false),
            "nothing readable yet (a promise): the tiles")
  }

  @Test func otherwiseTilesWithUninstallOnlyForApps() {
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: nil, dragged: [app]) == .tiles(uninstall: true))
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: .calendar, dragged: [photo]) == .tiles(uninstall: false))
    #expect(IslandDragRouting.route(open: true, openWidget: .calendar, remembered: .cleaner, dragged: [app]) == .tiles(uninstall: true),
            "an open non-drop widget wins over a remembered one")
    #expect(IslandDragRouting.route(open: false, openWidget: nil, remembered: nil,
                                    dragged: [URL(fileURLWithPath: "/tmp/Folder.APP")]) == .tiles(uninstall: true))
  }

  /// The Uninstall tile hands the app to the Cleaner, which opens on its leftovers review.
  @Test func uninstallTileHandsTheAppToTheCleaner() {
    let controller = CleanerController()
    controller.queueUninstall([photo, app], present: false)
    #expect(controller.consumePendingApp() == app)
    #expect(controller.consumePendingApp() == nil, "read once")
    controller.queueUninstall([photo], present: false)
    #expect(controller.consumePendingApp() == nil, "no app, nothing queued")
  }

  /// The drop row with an app in the drag: the configured tiles plus Uninstall at the end.
  @Test func uninstallTileRendersAtTheEndOfTheRow() throws {
    let size = CGSize(width: 520, height: 112)
    func render(_ uninstall: Bool) throws -> NSBitmapImageRep {
      let host = NSHostingView(rootView: QuickActionTilesRow(transform: { _ in }, uninstall: uninstall)
        .padding(12).frame(width: size.width, height: size.height).background(.black).preferredColorScheme(.dark))
      host.frame = CGRect(origin: .zero, size: size)
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      return bitmap
    }
    let with = try render(true)
    let without = try render(false)
    if let png = with.representation(using: .png, properties: [:]) {
      let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.context/renders")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try? png.write(to: folder.appendingPathComponent("drop-tiles-uninstall.png"))
    }
    // The last tile's column (right edge of the row) differs once Uninstall is added.
    var differing = 0
    let scale = CGFloat(with.pixelsWide) / size.width
    for y in stride(from: 20, to: Int(size.height) - 20, by: 4) {
      for x in stride(from: Int(size.width) - 90, to: Int(size.width) - 20, by: 4) {
        let a = with.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.brightnessComponent ?? 0
        let b = without.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.brightnessComponent ?? 0
        if abs(a - b) > 0.05 { differing += 1 }
      }
    }
    #expect(differing > 20, "an extra tile at the end of the row")
  }

  /// A synthetic drag payload, as Finder sends it, loads into the tile's receive closure.
  @Test func syntheticFinderDragLoadsTheAppURL() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qs-drag-\(UUID())/Example.app")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
    let provider = NSItemProvider(contentsOf: directory)!
    let urls: [URL] = await withCheckedContinuation { continuation in
      let accepted = FileDropLoader.load([provider]) { continuation.resume(returning: $0) }
      if !accepted { continuation.resume(returning: []) }
    }
    #expect(urls.map(\.lastPathComponent) == ["Example.app"])
    #expect(IslandDragRouting.carriesApp(urls))
  }
}
