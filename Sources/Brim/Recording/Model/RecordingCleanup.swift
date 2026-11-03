// RecordingCleanup.swift
// Brim
//
// The end of a project folder's life. A saved recording has `project.json` and is kept until the
// user removes it. What is left are folders cut off by a crash, a forced quit or a metadata write
// that failed: a `recording.mov` with no `project.json`, which Studio cannot list. The movie is
// written in fragments, so it usually plays up to the moment it was cut: at launch such a folder
// gets its project rebuilt from the movie and is listed again. Only a folder whose movie does not
// play goes, to the Trash and once it is a day old. Nothing a window or the recorder refers to is
// touched.

import Foundation

enum RecordingCleanup {
    struct Folder: Equatable {
        let url: URL
        /// `project.json` exists (even if it can't be read): the user saved this recording.
        let hasMetadata: Bool
        /// The newest modification time of the folder and anything in it.
        let lastModified: Date
    }

    struct SweepResult: Equatable {
        /// Folders whose project was rebuilt from their movie.
        var recovered: [URL] = []
        /// Folders moved to the Trash because their movie does not play.
        var trashed: [URL] = []
    }

    /// A day: well past any recording in progress, and time enough to notice a missing one.
    static let minimumAge: TimeInterval = 24 * 60 * 60
    /// Untouched this long, an unsaved folder is from an earlier run (a recording in progress
    /// writes a fragment every few seconds), so its project can be rebuilt.
    static let recoveryAge: TimeInterval = 60
    /// Shorter than this, a cut-off movie is not worth keeping.
    static let minimumPlayable: Double = 0.5

    /// Unsaved folders untouched for `minimumAge` that nothing refers to.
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

    /// Rebuilds the project of every unsaved folder whose movie plays (`probe` reads it), and
    /// moves to the Trash the old ones whose movie doesn't. A movie that plays is never trashed,
    /// even when its project can't be written yet (a disk that is still full): the next launch
    /// tries again.
    static func sweep(
        root: URL = RecordingLibrary.root, referenced: Set<URL>, now: Date = Date(), style: RecordingStyle = .standard,
        files: FileManager = .default, probe: (URL) async -> RecordingMetadata?,
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async -> SweepResult {
        let folders = scan(root, files: files)
        let unsaved = Set(orphans(in: folders, referenced: referenced, now: now, minimumAge: recoveryAge))
        var result = SweepResult()
        for folder in folders where unsaved.contains(folder.url) {
            let project = RecordingProject(folder: folder.url)
            if let movie = await probe(project.videoURL), movie.duration >= minimumPlayable {
                if (try? recover(project, from: movie, style: style)) != nil { result.recovered.append(folder.url) }
                continue
            }
            guard now.timeIntervalSince(folder.lastModified) >= minimumAge, (try? trash(folder.url)) != nil else { continue }
            result.trashed.append(folder.url)
        }
        return result
    }

    /// Writes the project files of a cut-off recording from what its movie says. The pointer
    /// track is lost with the crash, so the edit starts plain.
    static func recover(_ project: RecordingProject, from movie: RecordingMetadata, style: RecordingStyle) throws {
        var metadata = movie
        metadata.title = RecordingLibrary.title(for: movie.createdAt)
        try project.save(StudioEdit.initial(duration: movie.duration, track: .empty, style: style))
        try project.save(CursorTrack.empty)
        // Last: `project.json` is what makes the folder a saved recording.
        try project.save(metadata)
    }
}
