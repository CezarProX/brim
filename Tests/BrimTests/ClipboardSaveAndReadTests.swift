import AppKit
import Testing
@testable import Brim

@MainActor
struct ClipboardSaveAndReadTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func board() -> NSPasteboard { NSPasteboard(name: .init(UUID().uuidString)) }
    private func copy(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents(); pasteboard.setString(text, forType: .string)
    }

    @Test func coalescesSavesAndFlushesOnDemand() async throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let store = ClipboardStore(directory: root, pasteboard: pasteboard, saveDelay: 30)
        store.start()
        defer { store.stop() }
        let baseline = store.saveCount
        for text in ["one", "two", "three"] {
            copy(text, to: pasteboard)
            await store.captureChange()
        }
        #expect(store.entries.count == 3)
        #expect(store.saveCount == baseline)
        #expect(ClipboardStore(directory: root, pasteboard: pasteboard).entries.isEmpty)
        store.flushPendingSave()
        #expect(store.saveCount == baseline + 1)
        #expect(ClipboardStore(directory: root, pasteboard: pasteboard).entries == store.entries)
        store.flushPendingSave()
        #expect(store.saveCount == baseline + 1)
    }

    @Test func writesOnceAfterTheDelay() async throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let store = ClipboardStore(directory: root, pasteboard: pasteboard, saveDelay: 0.2)
        store.start()
        defer { store.stop() }
        let baseline = store.saveCount
        for text in ["a", "b"] { copy(text, to: pasteboard); await store.captureChange() }
        #expect(store.saveCount == baseline)
        try await Task.sleep(for: .milliseconds(600))
        #expect(store.saveCount == baseline + 1)
        // The delayed write runs on the I/O queue; flushing with nothing pending waits for it.
        store.flushPendingSave()
        #expect(store.saveCount == baseline + 1)
        #expect(ClipboardStore(directory: root, pasteboard: pasteboard).entries.count == 2)
    }

    @Test func stopFlushesPendingHistory() async throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let store = ClipboardStore(directory: root, pasteboard: pasteboard, saveDelay: 30)
        store.start()
        copy("keep me", to: pasteboard)
        await store.captureChange()
        store.stop()
        #expect(ClipboardStore(directory: root, pasteboard: pasteboard).entries.map(\.text) == ["keep me"])
    }

    @Test func slowSourceTimesOutWithoutBlockingTheMainActor() async throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let store = ClipboardStore(
            directory: root, pasteboard: pasteboard, readTimeout: 0.2,
            readSnapshot: { _ in Thread.sleep(forTimeInterval: 1.5); return .text("too late") })
        store.start()
        defer { store.stop() }
        copy("slow", to: pasteboard)
        let began = Date()
        await store.captureChange()
        #expect(Date().timeIntervalSince(began) < 1.0)
        #expect(store.entries.isEmpty)
        // The monitor is free again for the next copy.
        #expect(store.isMonitoring)
    }

    @Test func readerBoundsTextAndReadsOffMain() async throws {
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        let reader = ClipboardSnapshotReader(maxImageBytes: 1024, maxTextBytes: 8)
        let box = ClipboardPasteboardBox(pasteboard: pasteboard)
        copy("short", to: pasteboard)
        let ok = await ClipboardSnapshotReader.run(timeout: 2) { reader.read(box) }
        #expect(ok == .text("short"))
        copy("this is far too long", to: pasteboard)
        let big = await ClipboardSnapshotReader.run(timeout: 2) { reader.read(box) }
        #expect(big == nil)
    }

    @Test func pinningWhileACopyIsReadKeepsTheCopy() async throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let reader = ClipboardSnapshotReader(maxImageBytes: 1024, maxTextBytes: 1024)
        let store = ClipboardStore(
            directory: root, pasteboard: pasteboard,
            readSnapshot: { box in Thread.sleep(forTimeInterval: 0.3); return reader.read(box) })
        store.start()
        defer { store.stop() }
        copy("first", to: pasteboard)
        await store.captureChange()
        let first = try #require(store.entries.first)
        copy("second", to: pasteboard)
        let capture = Task { await store.captureChange() }
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.setPinned(first, true))
        await capture.value
        #expect(store.entries.compactMap(\.text).contains("second"))
    }

    private func items(_ range: ClosedRange<Int>) -> [ClipboardImportItem] {
        range.map {
            ClipboardImportItem(text: "item \($0)", date: Date(timeIntervalSince1970: TimeInterval($0)),
                                copies: 1, isPinned: false, sourceApp: nil)
        }
    }

    @Test func noLimitStillCapsTheEntryCountAndSaysSo() throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let settings = DropletRender.isolatedSettings()
        settings.clipboardHistoryLimit = 0
        let store = ClipboardStore(directory: root, pasteboard: pasteboard, maxCount: 50, settings: settings)
        store.importItems(items(1...40))
        #expect(!store.trimmedForSpace)
        store.importItems(items(41...60))
        #expect(store.entries.count == 50)
        #expect(store.trimmedForSpace)
    }

    @Test func anExistingHistoryIsKeptAtLaunch() throws {
        let root = directory(), pasteboard = board()
        defer { try? FileManager.default.removeItem(at: root); pasteboard.releaseGlobally() }
        let settings = DropletRender.isolatedSettings()
        settings.clipboardHistoryLimit = 0
        let before = ClipboardStore(directory: root, pasteboard: pasteboard, maxCount: 50, settings: settings)
        before.importItems(items(1...50))
        let after = ClipboardStore(directory: root, pasteboard: pasteboard, maxCount: 50, settings: settings)
        #expect(after.entries.count == 50)
        #expect(!after.trimmedForSpace)
        // "No limit" keeps the ceiling earlier versions had (1.0.8: 100,000), so an update never trims a
        // history they allowed. (A 6,000-entry history is too slow to build on the main actor in a test.)
        #expect(ClipboardStore.unlimitedCount >= 100_000)
    }
}
