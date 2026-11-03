// HistoryStore.swift
// Brim
//
// Persists a lightweight record of past saves / uploads / clipboard captures
// as JSON under Application Support, so the "Screenshot History" and "Upload
// History" menu items have something to show.

import Foundation

/// A single recorded capture event (save, upload, or clipboard-only copy).
struct HistoryEntry: Codable, Identifiable, Equatable {

    /// The kind of terminal action that produced this entry.
    enum Kind: String, Codable {
        case save
        case upload
        case clipboard
    }

    let id: UUID
    let date: Date
    let kind: Kind
    /// Where the file was written, if this entry came from a save.
    let fileURL: URL?
    /// The uploaded link, if this entry came from an upload.
    let link: URL?
    /// Human-readable pixel dimensions, e.g. "1920x1080".
    let pixelSize: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: Kind,
        fileURL: URL? = nil,
        link: URL? = nil,
        pixelSize: String
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.fileURL = fileURL
        self.link = link
        self.pixelSize = pixelSize
    }
}

/// JSON-file-backed store for `HistoryEntry` records.
///
/// The entries live on the main actor (they are mutated by user actions and
/// read back for a small UI list); the file is written on a serial background
/// queue, newest snapshot last, so a save never waits on the JSON write.
@MainActor
final class HistoryStore {

    static let shared = HistoryStore()

    /// The newest entries kept; older ones fall off. Upload links are public, so an endless
    /// record of them is a liability as much as a cost.
    static let maxEntries = 500

    private let fileURL: URL
    private var cachedEntries: [HistoryEntry]
    private let writeQueue = DispatchQueue(label: "io.github.cezarprox.brim.history", qos: .utility)
    /// The newest snapshot not written yet. A burst of adds becomes one write.
    private let pendingWrite = PendingSnapshot()

    init(fileURL: URL? = nil) {
        let resolvedURL = fileURL ?? Self.defaultFileURL()
        self.fileURL = resolvedURL
        self.cachedEntries = Self.bounded(Self.load(from: resolvedURL))
    }

    // MARK: - Public API

    /// Appends a new entry and persists the updated history to disk.
    func add(_ entry: HistoryEntry) {
        cachedEntries = Self.bounded(cachedEntries + [entry])
        persist()
    }

    /// The newest `maxEntries`, in the stored (oldest first) order.
    static func bounded(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        guard entries.count > maxEntries else { return entries }
        return Array(entries.sorted { $0.date < $1.date }.suffix(maxEntries))
    }

    /// Records a clipboard-only capture, but only if the user has opted in
    /// via `AppSettings.saveHistoryOfClipboardCaptures` — callers don't need
    /// to check the setting themselves.
    func recordClipboardCapture(size: String) {
        guard AppSettings.shared.saveHistoryOfClipboardCaptures else { return }
        add(HistoryEntry(kind: .clipboard, pixelSize: size))
    }

    /// Returns entries of the given kinds (most recent first), or all entries
    /// if `kinds` is `nil`.
    func entries(kinds: Set<HistoryEntry.Kind>? = nil) -> [HistoryEntry] {
        let filtered = kinds.map { kinds in cachedEntries.filter { kinds.contains($0.kind) } } ?? cachedEntries
        return filtered.sorted { $0.date > $1.date }
    }

    /// Removes the recorded history of the given kinds (all of it when `nil`) from memory and disk.
    func clear(kinds: Set<HistoryEntry.Kind>? = nil) {
        cachedEntries = kinds.map { kinds in cachedEntries.filter { !kinds.contains($0.kind) } } ?? []
        persist()
    }

    /// Waits until every write queued so far has reached the disk.
    func flush() {
        writeQueue.sync {}
    }

    // MARK: - Persistence

    private static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory

        let directory = appSupport.appendingPathComponent("Brim", isDirectory: true)
        return directory.appendingPathComponent("history.json")
    }

    private static func load(from url: URL) -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    private func persist() {
        guard pendingWrite.replace(with: cachedEntries) else { return }
        let fileURL = fileURL
        let pendingWrite = pendingWrite
        writeQueue.async {
            guard let snapshot = pendingWrite.take() else { return }
            let directory = fileURL.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

                let data = try encoder.encode(snapshot)
                try data.write(to: fileURL, options: .atomic)
            } catch {
                NSLog("Brim: failed to persist history to \(fileURL.path): \(error.localizedDescription)")
            }
        }
    }
}

/// A lock-guarded slot for the history snapshot waiting to be written.
private final class PendingSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: [HistoryEntry]?

    /// Stores `entries`; true when no write was waiting yet, so the caller schedules one.
    func replace(with entries: [HistoryEntry]) -> Bool {
        lock.withLock {
            defer { snapshot = entries }
            return snapshot == nil
        }
    }

    func take() -> [HistoryEntry]? {
        lock.withLock {
            defer { snapshot = nil }
            return snapshot
        }
    }
}
