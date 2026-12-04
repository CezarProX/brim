import AppKit
import Combine
import ImageIO

struct ShelfEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let pixelSize: String
}

/// Where one capture's files go.
private struct ShelfFiles: Sendable {
    let directory: URL
    let image: URL
    let thumbnail: URL
}

/// What the background step of `ShelfStore.add` wrote, and what it replaced.
private struct ShelfWrite: Sendable {
    let preview: Data
    let oldPNG: Data?
    let oldPreview: Data?
}

/// Owns only the private shelf cache. Main-actor isolation serializes mutations.
/// Callers should vend PNG data for dragging, since cached files can be evicted.
@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published private(set) var entries: [ShelfEntry] = []
    @Published private(set) var errorMessage: String?

    private let directory: URL
    private let maxCount: Int
    private let maxBytes: Int
    private let files = FileManager.default
    private var thumbnails: [UUID: NSImage] = [:]
    /// The last `add`, which the next one waits for.
    private var pendingAdd: Task<Void, Never>?
    /// Ids with an `add` in flight, so a cleanup meanwhile leaves their new files alone.
    private var writing: [UUID: Int] = [:]
    private var metadataURL: URL { directory.appendingPathComponent("entries.json") }

    init(directory: URL? = nil, maxCount: Int = 20, maxBytes: Int = 150 * 1024 * 1024) {
        self.directory = directory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0].appendingPathComponent("Brim/Shelf", isDirectory: true)
        self.maxCount = max(1, maxCount)
        self.maxBytes = max(1, maxBytes)
        do {
            try prepareDirectory()
            if files.fileExists(atPath: metadataURL.path) {
                let decoded = try JSONDecoder().decode([ShelfEntry].self, from: Data(contentsOf: metadataURL))
                var seen = Set<UUID>()
                entries = try bounded(decoded.filter {
                    seen.insert($0.id).inserted && files.fileExists(atPath: fileURL(for: $0).path)
                }.sorted { $0.date > $1.date })
                try persist(entries)
            }
            try cleanUnusedFiles()
        } catch {
            report(error)
            // The index is unreadable but the screenshots are still on disk: rebuild it from them
            // rather than let the next capture's cleanup delete every one.
            entries = recoveredEntries()
        }
    }

    /// Entries for the screenshots in the folder, newest first, when the index can't be read.
    private func recoveredEntries() -> [ShelfEntry] {
        let urls = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let recovered: [ShelfEntry] = urls.compactMap { url in
            guard url.pathExtension == "png", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            let size = NSImage(contentsOf: url).map(ImageEncoder.pixelSizeString(of:)) ?? ""
            return ShelfEntry(id: id, date: date, pixelSize: size)
        }
        return Array(recovered.sorted { $0.date > $1.date }.prefix(maxCount))
    }

    /// Stores a capture. The PNG encode, thumbnail and file writes run off the main thread; the
    /// entry is published when they finish. Adds run one after another in call order, so adding
    /// the same id again (an edit, Return then Cmd+C) still replaces the earlier image.
    ///
    /// - Parameter png: the capture's alpha-preserving PNG when the caller already has it (the
    ///   clipboard copy), so it is not encoded twice.
    @discardableResult
    func add(_ image: NSImage, id: UUID, png: Data? = nil) -> Task<Void, Never> {
        errorMessage = nil
        let entry = ShelfEntry(id: id, date: Date(), pixelSize: ImageEncoder.pixelSizeString(of: image))
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let target = ShelfFiles(directory: directory, image: fileURL(for: entry), thumbnail: thumbnailURL(entry))
        let maxBytes = maxBytes
        let previous = pendingAdd
        writing[id, default: 0] += 1
        let task = Task { [weak self] in
            await previous?.value
            let written = await Task.detached(priority: .userInitiated) {
                Result { try Self.writeFiles(png: png, cgImage: cgImage, to: target, maxBytes: maxBytes) }
            }.value
            self?.publish(entry, written: written)
        }
        pendingAdd = task
        return task
    }

    /// Main-actor half of `add`: index the files the background step wrote.
    private func publish(_ entry: ShelfEntry, written: Result<ShelfWrite, Error>) {
        defer {
            writing[entry.id, default: 1] -= 1
            if writing[entry.id] == 0 { writing[entry.id] = nil }
        }
        do {
            let files = try written.get()
            do {
                let updated = try bounded([entry] + entries.filter { $0.id != entry.id })
                try persist(updated)
                thumbnails[entry.id] = NSImage(data: files.preview)
                entries = updated
            } catch {
                try restore(files.oldPNG, to: fileURL(for: entry))
                try restore(files.oldPreview, to: thumbnailURL(entry))
                throw error
            }
            try cleanUnusedFiles()
        } catch {
            report(error)
        }
    }

    /// Encodes and writes one capture. Runs off the main actor; touches nothing but `target`.
    nonisolated private static func writeFiles(png: Data?, cgImage: CGImage?, to target: ShelfFiles, maxBytes: Int) throws -> ShelfWrite {
        guard let png = try png ?? cgImage.map(ImageEncoder.pngDataPreservingAlpha(from:)) else {
            throw StoreError.missingImage
        }
        let preview = try thumbnailData(png)
        guard png.count + preview.count <= maxBytes else { throw StoreError.tooLarge }
        let files = FileManager.default
        try files.createDirectory(at: target.directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let oldPNG = files.fileExists(atPath: target.image.path) ? try Data(contentsOf: target.image) : nil
        let oldPreview = files.fileExists(atPath: target.thumbnail.path) ? try Data(contentsOf: target.thumbnail) : nil
        do {
            try writePrivateFile(png, to: target.image)
            try writePrivateFile(preview, to: target.thumbnail)
        } catch {
            try? restoreFile(oldPNG, to: target.image)
            try? restoreFile(oldPreview, to: target.thumbnail)
            throw error
        }
        return ShelfWrite(preview: preview, oldPNG: oldPNG, oldPreview: oldPreview)
    }

    func remove(_ entry: ShelfEntry) {
        update(entries.filter { $0.id != entry.id })
    }

    func clear() {
        update([])
    }

    func image(for entry: ShelfEntry) -> NSImage? {
        guard let result = NSImage(contentsOf: fileURL(for: entry)) else {
            report(StoreError.missingImage)
            return nil
        }
        return result
    }

    func thumbnail(for entry: ShelfEntry) -> NSImage? {
        if let cached = thumbnails[entry.id] { return cached }
        guard let image = NSImage(contentsOf: thumbnailURL(entry)) else {
            // This getter is used while SwiftUI renders; never publish here.
            return nil
        }
        thumbnails[entry.id] = image
        return image
    }

    /// Loads the newest thumbnails into memory off the main thread (`ThumbnailPrewarm`).
    func prewarmThumbnails(limit: Int = 48) {
        let files = entries.prefix(limit).filter { thumbnails[$0.id] == nil }.map { ($0.id, thumbnailURL($0)) }
        ThumbnailPrewarm.load(files) { [weak self] decoded in
            guard let self else { return }
            for item in decoded where self.thumbnails[item.id] == nil && self.entries.contains(where: { $0.id == item.id }) {
                self.thumbnails[item.id] = item.image
            }
        }
    }

    func fileURL(for entry: ShelfEntry) -> URL {
        directory.appendingPathComponent("\(entry.id.uuidString).png")
    }

    private func thumbnailURL(_ entry: ShelfEntry) -> URL {
        directory.appendingPathComponent("\(entry.id.uuidString)-thumb.png")
    }

    private func update(_ updated: [ShelfEntry]) {
        errorMessage = nil
        do {
            try persist(updated)
            entries = updated
            try cleanUnusedFiles()
        } catch {
            report(error)
        }
    }

    private func prepareDirectory() throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try Self.writePrivateFile(data, to: url)
    }

    nonisolated private static func writePrivateFile(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    nonisolated private static func restoreFile(_ data: Data?, to url: URL) throws {
        if let data { try writePrivateFile(data, to: url) }
        else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func persist(_ updated: [ShelfEntry]) throws {
        try writePrivate(JSONEncoder().encode(updated), to: metadataURL)
    }

    private func restore(_ data: Data?, to url: URL) throws {
        try Self.restoreFile(data, to: url)
    }

    private func bounded(_ candidates: [ShelfEntry]) throws -> [ShelfEntry] {
        var bytes = 0
        var result: [ShelfEntry] = []
        for entry in candidates.prefix(maxCount) {
            let urls = [fileURL(for: entry), thumbnailURL(entry)]
            let size = try urls.reduce(0) { total, url in
                guard files.fileExists(atPath: url.path) else { return total }
                let attributes = try files.attributesOfItem(atPath: url.path)
                return total + ((attributes[.size] as? NSNumber)?.intValue ?? 0)
            }
            guard size <= maxBytes - bytes else { break }
            bytes += size
            result.append(entry)
        }
        return result
    }

    /// UUID-only ownership checks keep unrelated files and user originals untouched.
    private func cleanUnusedFiles() throws {
        let retained = Set(entries.map(\.id))
        thumbnails = thumbnails.filter { retained.contains($0.key) }
        for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard url.pathExtension == "png" else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            let identifier = name.hasSuffix("-thumb") ? String(name.dropLast(6)) : name
            // A capture still being written in the background is not on the index yet.
            guard let id = UUID(uuidString: identifier), !retained.contains(id), writing[id] == nil else { continue }
            try files.removeItem(at: url)
        }
    }

    nonisolated private static func thumbnailData(_ png: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 480,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { throw StoreError.missingImage }
        return try ImageEncoder.pngDataPreservingAlpha(from: NSImage(cgImage: cgImage, size: .zero))
    }

    private func report(_ error: Error) {
        errorMessage = L10n.tr("Couldn't update the screenshot shelf. %@", error.localizedDescription)
    }

    private enum StoreError: LocalizedError {
        case tooLarge
        case missingImage

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "This screenshot exceeds the shelf's storage limit."
            case .missingImage: return "The cached screenshot couldn't be read."
            }
        }
    }
}
