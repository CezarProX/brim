import AppKit
import Combine
import Foundation
import Testing

@testable import Brim

@MainActor
@Suite(.serialized)
struct FileTrayStoreTests {
  private let root: URL
  private let storage: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("Brim-Tray-\(UUID().uuidString)", isDirectory: true)
    storage = root.appendingPathComponent("storage", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  private func file(_ name: String, contents: String = "hello") throws -> URL {
    let url = root.appendingPathComponent(name)
    try Data(contents.utf8).write(to: url)
    return url
  }

  private func image(_ name: String) throws -> URL {
    let url = root.appendingPathComponent(name)
    let image = NSImage(size: NSSize(width: 8, height: 8))
    image.lockFocus()
    NSColor.systemRed.setFill()
    NSRect(x: 0, y: 0, width: 8, height: 8).fill()
    image.unlockFocus()
    try ImageEncoder.pngDataPreservingAlpha(from: image).write(to: url)
    return url
  }

  @Test func drawingReusesResolvedLocationsUntilTheTrayChanges() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    let a = try file("a.txt")
    store.add([a])
    let item = try #require(store.items.first)
    #expect(store.displayURL(for: item).lastPathComponent == "a.txt")

    // The bookmark follows a moved file; drawing keeps the remembered location until asked again.
    let moved = root.appendingPathComponent("moved.txt")
    try FileManager.default.moveItem(at: a, to: moved)
    #expect(store.url(for: item).lastPathComponent == "moved.txt")
    #expect(store.displayURL(for: item).lastPathComponent == "a.txt")
    store.refreshLocations()
    #expect(store.displayURL(for: item).lastPathComponent == "moved.txt")
    #expect(store.exists(item))

    // Any change to the items starts over too.
    let back = root.appendingPathComponent("back.txt")
    try FileManager.default.moveItem(at: moved, to: back)
    store.add([try file("b.txt")])
    #expect(store.displayURL(for: item).lastPathComponent == "back.txt")
  }

  @Test func refreshingLocationsRedrawsTheTray() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    store.add([try file("a.txt")])
    let item = try #require(store.items.first)
    _ = store.displayURL(for: item)
    var changes = 0
    let watch = store.objectWillChange.sink { changes += 1 }
    defer { watch.cancel() }
    // Called when the tray appears, after its first draw read the remembered locations.
    store.refreshLocations()
    #expect(changes == 1)
  }

  @Test func droppedCopiesInUseIncludeClipboardHistoryFiles() {
    let tray = FileTrayItem(id: UUID(), addedAt: .now, bookmark: Data(), path: "/d/1/tray.png")
    let basket = URL(fileURLWithPath: "/d/2/basket.png")
    func entry(_ kind: ClipboardEntry.Kind, _ text: String) -> ClipboardEntry {
      ClipboardEntry(id: UUID(), date: .now, kind: kind, text: text, fingerprint: text, byteCount: 0, pixelSize: nil)
    }
    let copied = entry(.file, "/d/3/copied.png\n/d/4/other.png")
    let text = entry(.text, "/d/5/not-a-file.png")
    let kept = FileTrayStore.droppedPathsInUse(tray: [tray], baskets: [basket], clipboard: [copied, text])
    #expect(kept == ["/d/1/tray.png", "/d/2/basket.png", "/d/3/copied.png", "/d/4/other.png"])
  }

  @Test func addsExistingFilesOnceAndPersists() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    let a = try file("a.txt")
    let b = try file("b.txt")
    let missing = root.appendingPathComponent("missing.txt")
    #expect(store.add([a, b, missing, a]) == 2)
    #expect(store.add([a]) == 0)
    #expect(store.items.count == 2)
    #expect(store.totalBytes() == 10)

    let reloaded = FileTrayStore(directory: storage, flashes: nil)
    #expect(Set(reloaded.items.map { reloaded.url(for: $0).lastPathComponent }) == ["a.txt", "b.txt"])
    reloaded.remove([reloaded.items[0].id])
    #expect(reloaded.items.count == 1)
  }

  @Test func followsARenamedFileThroughItsBookmark() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    store.add([try file("draft.txt")])
    let item = try #require(store.items.first)
    store.rename(item, to: "final.txt")
    #expect(store.url(for: try #require(store.items.first)).lastPathComponent == "final.txt")
    store.rename(try #require(store.items.first), to: "../escape.txt")
    #expect(store.url(for: try #require(store.items.first)).lastPathComponent == "final.txt")
  }

  @Test func uniqueNamesNeverOverwrite() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try file("Archive.zip")
    let next = FileTrayStore.uniqueURL(in: root, name: "Archive", fileExtension: "zip")
    #expect(next.lastPathComponent == "Archive 2.zip")
  }

  @Test func convertsImagesBesideTheOriginal() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    store.add([try image("shot.png"), try file("notes.txt")])
    await store.convert(store.items, to: .jpeg)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("shot.jpeg").path)
      || FileManager.default.fileExists(atPath: root.appendingPathComponent("shot.jpg").path))
    #expect(store.items.count == 3)
  }

  @Test func zipsTheSelectionIntoTheTray() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = FileTrayStore(directory: storage, flashes: nil)
    store.add([try file("one.txt"), try file("two.txt")])
    await store.zip(store.items)
    let archive = root.appendingPathComponent("Archive.zip")
    #expect(FileManager.default.fileExists(atPath: archive.path))
    #expect(store.items.contains { store.url(for: $0).lastPathComponent == "Archive.zip" })
  }
}
