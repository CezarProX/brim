import AppKit
import Testing
@testable import Brim

@MainActor
struct ShelfStoreTests {
    private func image(_ width: Int = 16) throws -> NSImage {
        let context = try #require(CGContext(data: nil, width: width, height: 12,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: 12))
        return NSImage(cgImage: try #require(context.makeImage()), size: .zero)
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    /// The clipboard copy already encoded the PNG: the Shelf stores those bytes, not a second encode.
    @Test func reusesTheCallersPNG() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let png = try ImageEncoder.pngDataPreservingAlpha(from: try image(20))
        await store.add(try image(20), id: UUID(), png: png).value
        let entry = try #require(store.entries.first)
        #expect(try Data(contentsOf: store.fileURL(for: entry)) == png)
        #expect(store.thumbnail(for: entry) != nil)
    }

    /// Clearing the Shelf while a capture is still being written must not delete its new files.
    @Test func cleanupDuringAnAddKeepsTheNewFiles() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let id = UUID()
        let adding = store.add(try image(), id: id)
        store.clear()
        await adding.value
        let entry = try #require(store.entries.first)
        #expect(entry.id == id)
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: entry).path))
    }

    @Test func persistsImagesAndReplacesCaptureWithoutDuplicates() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let first = UUID(), second = UUID()
        // Not awaited in between: the adds still land in call order.
        store.add(try image(), id: first)
        store.add(try image(), id: second)
        await store.add(try image(24), id: first).value
        #expect(store.entries.map(\.id) == [first, second])
        let reopened = ShelfStore(directory: root)
        #expect(reopened.entries == store.entries)
        let entry = try #require(reopened.entries.first)
        #expect(entry.pixelSize == "24x12")
        #expect(reopened.image(for: entry) != nil)
        #expect(reopened.thumbnail(for: entry) != nil)
        #expect(reopened.errorMessage == nil)
    }

    /// An unreadable index must not cost the user their screenshots on the next capture.
    @Test func unreadableIndexKeepsTheScreenshots() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let kept = UUID()
        await store.add(try image(), id: kept).value
        let keptURL = store.fileURL(for: try #require(store.entries.first))
        let index = try #require(try FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasSuffix(".json") })
        try Data("{ not json".utf8).write(to: root.appendingPathComponent(index))
        let reopened = ShelfStore(directory: root)
        #expect(reopened.entries.map(\.id) == [kept])
        await reopened.add(try image(), id: UUID()).value
        #expect(FileManager.default.fileExists(atPath: keptURL.path))
        #expect(reopened.entries.count == 2)
    }

    @Test func evictsOldImagesAndOnlyClearsOwnedFiles() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root, maxCount: 2)
        await store.add(try image(), id: UUID()).value
        let oldURL = store.fileURL(for: try #require(store.entries.first))
        await store.add(try image(), id: UUID()).value
        await store.add(try image(), id: UUID()).value
        #expect(store.entries.count == 2)
        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
        let unrelated = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        store.remove(try #require(store.entries.first))
        #expect(store.entries.count == 1)
        store.clear()
        #expect(store.entries.isEmpty)
        #expect(ShelfStore(directory: root).entries.isEmpty)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test func rejectsOversizedCaptureAndReportsFailure() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root, maxBytes: 1)
        await store.add(try image(), id: UUID()).value
        #expect(store.entries.isEmpty)
        #expect(store.errorMessage != nil)
    }

    @Test func byteBudgetEvictsOlderCaptures() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try image()
        let initial = ShelfStore(directory: root)
        await initial.add(source, id: UUID()).value
        let entry = try #require(initial.entries.first)
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let bytes = try urls.filter { $0.pathExtension == "png" }.reduce(0) {
            try $0 + Data(contentsOf: $1).count
        }
        let limited = ShelfStore(directory: root, maxBytes: bytes + 1)
        let newest = UUID()
        await limited.add(source, id: newest).value
        #expect(limited.entries.map(\.id) == [newest])
        #expect(!FileManager.default.fileExists(atPath: initial.fileURL(for: entry).path))
    }

    @Test func failedMetadataWritePreservesExistingCapture() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        let id = UUID()
        await store.add(try image(), id: id).value
        let original = try #require(store.entries.first)
        let originalData = try Data(contentsOf: store.fileURL(for: original))
        let metadata = root.appendingPathComponent("entries.json")
        try FileManager.default.removeItem(at: metadata)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false)
        await store.add(try image(24), id: id).value
        #expect(store.entries == [original])
        #expect(try Data(contentsOf: store.fileURL(for: original)) == originalData)
        #expect(store.errorMessage != nil)
        store.clear()
        #expect(store.entries == [original])
    }

    @Test func cleansOrphansAndReportsMissingImages() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(directory: root)
        await store.add(try image(), id: UUID()).value
        let entry = try #require(store.entries.first)
        #expect(store.thumbnail(for: entry) != nil)
        #expect(store.thumbnail(for: entry) != nil)
        try FileManager.default.removeItem(at: store.fileURL(for: entry))
        #expect(store.image(for: entry) == nil)
        #expect(store.errorMessage != nil)
        let reopened = ShelfStore(directory: root)
        #expect(reopened.entries.isEmpty)
        #expect(reopened.thumbnail(for: entry) == nil)
        let permissions = try FileManager.default.attributesOfItem(atPath: root.path)
        #expect((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test func reportsInvalidStorageAndCorruptMetadata() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root)
        let invalid = ShelfStore(directory: root)
        await invalid.add(try image(), id: UUID()).value
        #expect(invalid.entries.isEmpty)
        #expect(invalid.errorMessage != nil)
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: root.appendingPathComponent("entries.json"))
        let corrupt = ShelfStore(directory: root)
        #expect(corrupt.entries.isEmpty)
        #expect(corrupt.errorMessage != nil)
    }
}
