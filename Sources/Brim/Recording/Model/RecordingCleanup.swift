// RecordingCleanup.swift
// Brim
//
// The end of a project folder's life. A saved recording has `project.json` and is kept until the
// user removes it. A recording that failed or was discarded is deleted on the spot by
// `RecordingController`. What is left are folders cut off by a crash or a forced quit: a raw
// `recording.mov` with no `project.json`, which Studio cannot list. Those go to the Trash at
// launch once they are old enough that nothing can still be writing them, and never while a
// window or the recorder refers to them.

import Foundation

enum RecordingCleanup {
    struct Folder: Equatable {
        let url: URL
        /// `project.json` exists (even if it can't be read): the user saved this recording.
        let hasMetadata: Bool
        /// The newest modification time of the folder and anything in it.
        let lastModified: Date
    }

    /// A day: well past any recording in progress, and time enough to notice a missing one.
    static let minimumAge: TimeInterval = 24 * 60 * 60

    /// Folders to move to the Trash: never saved, untouched for `minimumAge`, not referenced.
    static func orphans(
        in folders: [Folder], referenced: Set<URL>, now: Date, minimumAge: TimeInterval = minimumAge
    ) -> [URL] {
        let kept = Set(referenced.map { $0.standardizedFileURL.path })
        return folders
            .filter { !$0.hasMetadata && now.timeIntervalSince($0.lastModified) >= minimumAge }
            .filter { !kept.contains($0.url.standardizedFileURL.path) }
            .map(\.url)
    }

    /// The `.qsrec` folders under `root`.
    static func scan(_ root: URL, files: FileManager = .default) -> [Folder] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? []
        return folders.filter { $0.pathExtension == RecordingProject.folderExtension }.map { folder in
            let children = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            let dates = ([folder] + children).compactMap {
                try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate
            }
            return Folder(
                url: folder,
                hasMetadata: files.fileExists(atPath: RecordingProject(folder: folder).metadataURL.path),
                lastModified: dates.max() ?? .distantPast)
        }
    }

    /// Moves orphaned folders to the Trash (recoverable, unlike a delete). Returns how many went.
    @discardableResult
    static func sweep(
        root: URL = RecordingLibrary.root, referenced: Set<URL>, now: Date = Date(), files: FileManager = .default
    ) -> Int {
        orphans(in: scan(root, files: files), referenced: referenced, now: now).reduce(0) { moved, url in
            (try? files.trashItem(at: url, resultingItemURL: nil)) == nil ? moved : moved + 1
        }
    }
}
