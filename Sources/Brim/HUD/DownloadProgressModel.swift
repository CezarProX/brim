import AppKit
import Combine
import Foundation

/// What the compact island shows while a download runs.
struct DownloadSnapshot: Equatable {
    let name: String
    let bytes: Int64
    /// nil when the browser does not expose the total (Chrome, Firefox): no bar and no percent then.
    let fraction: Double?
    /// From the observed rate only; nil until two samples arrived, or while the download stalls.
    let secondsLeft: TimeInterval?
    let count: Int

    var timeLeftText: String? { secondsLeft.map(DownloadETA.format) }
    /// Whole percent, rounded down so only a finished file reads 100.
    var percent: Int? { fraction.map { min(100, max(0, Int(($0 * 100).rounded(.down)))) } }
    /// Left of the camera, beside the arrow: the time left; nothing while the rate is unknown.
    var leadingText: String? { timeLeftText }
    /// Right of the camera, beside the bar: the percent, else the size so far.
    var trailingText: String {
        percent.map { "\($0)" } ?? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Watches ~/Downloads for partial files, estimates progress and time left, and announces completion
/// with Open / Show in Finder. Needs folder access, so it only runs when downloads are switched on.
@MainActor
final class DownloadProgressModel: ObservableObject {
    static let shared = DownloadProgressModel()
    @Published private(set) var active: DownloadSnapshot?

    private struct Tracked { var eta = DownloadETA(); var startedAt: Date; var last: DownloadEntry }
    private var tracked: [String: Tracked] = [:]
    private var primed = false
    private var timer: Timer?
    /// A folder scan is in flight; bumped by `stop()` so a late result is dropped.
    private var scanning = false
    private var scanGeneration = 0
    private let folder: () -> URL?
    private let flashes = IslandFlashCenter.shared

    init(folder: @escaping () -> URL? = { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }) {
        self.folder = folder
    }

    /// The first-run tour's sample download; the watcher never runs on such a model.
    func showPreview(_ snapshot: DownloadSnapshot?) { active = snapshot }

    /// Call from the settings refresh: starts or stops the 1 s watcher to match the settings.
    func refresh() {
        let settings = AppSettings.shared
        guard settings.downloadFlashesEnabled else { stop(); return }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollInBackground() }
        }
        timer?.tolerance = 0.3
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        scanGeneration += 1
        scanning = false
        tracked = [:]
        primed = false
        if active != nil { active = nil }
    }

    func poll(now: Date = .now) {
        guard let folder = folder() else { return }
        apply(DownloadScanner.scan(folder: folder), in: folder, now: now)
    }

    /// The watcher's scan: listing a large Downloads folder every second stays off the main thread.
    private func pollInBackground() {
        guard !scanning, let folder = folder() else { return }
        scanning = true
        let generation = scanGeneration
        Task.detached(priority: .utility) { [weak self] in
            let entries = DownloadScanner.scan(folder: folder)
            await MainActor.run { [weak self] in
                guard let self, self.scanGeneration == generation else { return }
                self.scanning = false
                self.apply(entries, in: folder, now: .now)
            }
        }
    }

    /// Core state update, separated from file access so tests can drive it.
    func apply(_ entries: [DownloadEntry], in folder: URL, now: Date) {
        let current = Dictionary(entries.map { ($0.partialName, $0) }, uniquingKeysWith: { first, _ in first })
        for (name, entry) in current {
            var item = tracked[name] ?? Tracked(startedAt: now, last: entry)
            item.eta.add(bytes: entry.bytes, at: now)
            item.last = entry
            if tracked[name] == nil, primed, !AppSettings.shared.downloadProgressRing {
                flashes.show("Downloading", symbol: "arrow.down.circle.fill", tint: .blue)
            }
            tracked[name] = item
        }
        for (name, item) in tracked where current[name] == nil {
            tracked[name] = nil
            if primed { finished(item, folder: folder, now: now) }
        }
        primed = true
        publish(now: now)
    }

    private func publish(now: Date) {
        guard AppSettings.shared.downloadProgressRing,
              let lead = tracked.values.max(by: { $0.last.bytes < $1.last.bytes }) else {
            if active != nil { active = nil }
            return
        }
        let entry = lead.last
        let snapshot = DownloadSnapshot(
            name: entry.finalName, bytes: entry.bytes,
            fraction: DownloadETA.fraction(bytes: entry.bytes, total: entry.totalBytes),
            secondsLeft: lead.eta.secondsLeft(bytes: entry.bytes, total: entry.totalBytes, now: now), count: tracked.count)
        if snapshot != active { active = snapshot }
    }

    private func finished(_ item: Tracked, folder: URL, now: Date) {
        let target = folder.appendingPathComponent(item.last.finalName)
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        // The landed file: its name, then its real size and the folder it went to.
        let size = (try? target.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]))
            .flatMap { $0.isDirectory == true ? nil : $0.fileSize.map(Int64.init) }
        let landing = DownloadLanding.detail(
            bytes: size, folderName: FileManager.default.displayName(atPath: folder.path))
        flashes.show(
            item.last.finalName, symbol: "checkmark.circle", tint: .white, duration: 6, kind: .general,
            detail: landing, action: HUDAction(title: "Open", symbol: "arrow.up.forward.app") {
                NSWorkspace.shared.open(target)
            },
            secondaryAction: HUDAction(title: "Show in Finder", symbol: "magnifyingglass") {
                NSWorkspace.shared.activateFileViewerSelecting([target])
            }, shortTitle: "Downloaded", autoOpenCard: 4)
        LongTaskNotifier.shared.finished(
            title: "Download finished", body: item.last.finalName, duration: now.timeIntervalSince(item.startedAt))
    }
}
