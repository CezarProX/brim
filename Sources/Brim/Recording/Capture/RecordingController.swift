// RecordingController.swift
// Brim
//
// The recorder's state machine: bar → (area pick) → countdown → recording ⇄ paused → saving →
// Studio. Entry points: the menu-bar item, the Command Center tile, the hotkey (default ⌃⇧5,
// toggles start/stop) and the island's Stop / Pause buttons.

import AppKit
import AVFoundation
import os

@MainActor
final class RecordingController: NSObject, ObservableObject {
    static let shared = RecordingController()
    private static let log = Logger(subsystem: "io.github.cezarprox.brim", category: "recording")

    enum Phase: Equatable { case idle, choosing, preparing, countdown, recording, paused, saving }

    @Published private(set) var phase: Phase = .idle

    private let settings: AppSettings
    private let bar = RecordingBarPanel()
    private let countdown = RecordingCountdown()
    private let pointer = CursorTrackRecorder()
    private let hotkey = DropletHotkey()
    private var barModel: RecordingBarModel?
    private var session: Session?

    private struct Session {
        let recorder: ScreenRecorder
        let target: ResolvedRecordingTarget
        let project: RecordingProject
        let options: ScreenRecorder.Options
        let createdAt: Date
        var activeSince: Date
        var elapsedBeforePause: TimeInterval = 0
    }

    init(settings: AppSettings = .shared) {
        self.settings = settings
        super.init()
    }

    var isRecording: Bool { phase == .recording || phase == .paused }
    /// Callers waiting for a save already in progress (quitting while it finishes).
    private var savingCompletions: [() -> Void] = []
    /// A recording is running or still being written to disk.
    var hasUnsavedRecording: Bool { isRecording || phase == .saving }

    // MARK: Lifecycle

    func start() {
        registerHotkey()
        sweepOrphanedProjects()
    }

    /// Folders a crash, a forced quit or a failed save left without `project.json` get it back
    /// when their movie plays, and the newest opens in Studio; only ones that don't play go to the
    /// Trash (see `RecordingCleanup`). Anything a window or the recorder holds stays.
    private func sweepOrphanedProjects() {
        var referenced = Set(StudioWindowController.open.compactMap { $0.model.project?.folder })
        if let session { referenced.insert(session.project.folder) }
        let style = settings.studioDefaultStyle
        Task {
            let result = await RecordingCleanup.sweep(referenced: referenced, style: style) { video in
                await StudioWindowController.metadata(forVideoAt: video)
            }
            showRecovered(result.recovered)
        }
    }

    private func showRecovered(_ folders: [URL]) {
        let projects = folders.map(RecordingProject.init(folder:))
        guard let newest = projects.compactMap({ project in (try? project.loadMetadata()).map { (project, $0.createdAt) } })
            .max(by: { $0.1 < $1.1 })?.0 else { return }
        Self.log.notice("Recovered \(projects.count) cut-off recording(s)")
        let message = projects.count == 1 ? L10n.tr("Recovered a recording that was cut off")
            : L10n.tr("Recovered %lld recordings that were cut off", projects.count)
        IslandFlashCenter.shared.show(message, symbol: "arrow.counterclockwise.circle.fill", tint: .orange)
        StudioWindowController.open(project: newest)
    }

    func registerHotkey() {
        hotkey.onPress = { [weak self] in self?.toggle() }
        let binding = settings.recordScreenShortcut
        if binding.isSet { hotkey.register(keyCode: binding.keyCode, modifiers: binding.modifiers) } else { hotkey.unregister() }
    }

    /// Called when the app quits. A recording in progress was already saved by
    /// `AppDelegate.applicationShouldTerminate`; one still half-written stays on disk.
    func shutdown() {
        hotkey.unregister()
        guard session != nil else { return }
        _ = pointer.stop()
        // Still being written (the quit didn't wait any longer). Cancelling the writer would
        // delete the movie; left as it is, it plays up to its last fragment and the next launch
        // recovers it.
    }

    /// Hotkey / menu / tile: open the recorder, or stop the current recording.
    func toggle() {
        switch phase {
        case .idle: showBar()
        case .choosing: closeBar()
        case .countdown: countdown.close()
        case .recording, .paused: stop()
        case .preparing, .saving: break
        }
    }

    func showBar() {
        guard phase == .idle || phase == .choosing else { return }
        let model = RecordingBarModel(settings: settings)
        model.onClose = { [weak self] in self?.closeBar() }
        model.onRecord = { [weak self, weak model] in
            guard let self, let model else { return }
            self.begin(kind: model.kind, windowID: model.windowID)
        }
        barModel = model
        bar.show(model: model)
        phase = .choosing
    }

    private func closeBar() {
        bar.close()
        barModel = nil
        if phase == .choosing { phase = .idle }
    }

    // MARK: Starting

    private func begin(kind: RecordingSourceKind, windowID: CGWindowID?) {
        bar.close()
        phase = .preparing
        Task {
            switch kind {
            case .display: await prepare(.display(RecordingSourceResolver.displayUnderPointer()))
            case .window:
                guard let windowID else { return finishWithoutRecording() }
                await prepare(.window(windowID))
            case .area: await pickArea()
            }
        }
    }

    private func pickArea() async {
        do {
            let frozen = try await ScreenCapturer.captureFullScreens()
            RecordingAreaPicker.shared.pick(frozen: frozen) { [weak self] result in
                guard let self else { return }
                guard let (display, rect) = result else { return self.finishWithoutRecording() }
                Task { await self.prepare(.area(display, rect)) }
            }
        } catch {
            report(error)
        }
    }

    private func prepare(_ target: RecordingTarget) async {
        var options = ScreenRecorder.Options(fps: settings.recordingFPS, systemAudio: settings.recordingSystemAudio,
                                             microphone: settings.recordingMicrophone)
        if options.microphone, !(await Self.microphoneAllowed()) {
            options.microphone = false
            IslandFlashCenter.shared.show(L10n.tr("Microphone access is not allowed, so this recording will not include narration."),
                                          symbol: "mic.slash.fill", tint: .orange)
        }
        var created: RecordingProject?
        do {
            let resolved = try await RecordingSourceResolver.resolve(target, retina: settings.recordingRetina)
            let project = try RecordingProject.create(in: RecordingLibrary.root)
            created = project
            let recorder = try ScreenRecorder(target: resolved, options: options, outputURL: project.videoURL)
            let screen = NSScreen.screens.first { screen in
                screen.recordingDisplayID.map { CGDisplayBounds($0).intersects(resolved.captureRect) } ?? false
            }
            phase = .countdown
            guard await countdown.run(seconds: settings.recordingCountdown, on: screen) else {
                await recorder.cancel()
                try? FileManager.default.removeItem(at: project.folder)
                return finishWithoutRecording()
            }
            // Set before the stream starts: a writer that fails on its first frames reports once.
            recorder.onStreamStopped = { error in
                Task { @MainActor in
                    RecordingController.log.error("Stream stopped: \(error.localizedDescription, privacy: .public)")
                    RecordingController.shared.stop()
                }
            }
            // Disk full or an encoder error: stop now and keep what is on disk, rather than let the
            // user record on while every frame is dropped.
            recorder.onWriterFailed = { error in
                Task { @MainActor in
                    RecordingController.log.error("Writer failed: \(error.localizedDescription, privacy: .public)")
                    RecordingController.shared.stop()
                }
            }
            pointer.start(window: target.windowID)
            try await recorder.start()
            let now = Date()
            session = Session(recorder: recorder, target: resolved, project: project, options: options, createdAt: now, activeSince: now)
            phase = .recording
            publishActivity()
        } catch {
            _ = pointer.stop()
            // Nothing was recorded into it: a failed start leaves no folder behind.
            if let created { try? FileManager.default.removeItem(at: created.folder) }
            report(error)
        }
    }

    private static func microphoneAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    // MARK: Pause / stop

    func togglePause() {
        guard var session else { return }
        if phase == .recording {
            session.recorder.pause()
            session.elapsedBeforePause += Date().timeIntervalSince(session.activeSince)
            phase = .paused
        } else if phase == .paused {
            session.recorder.resume()
            session.activeSince = Date()
            phase = .recording
        }
        self.session = session
        publishActivity()
    }

    /// Ends the recording and saves it. `openStudio` false (quitting) saves without opening the
    /// editor; `completion` runs once the file is safe or the save failed.
    func stop(openStudio: Bool = true, completion: (() -> Void)? = nil) {
        if phase == .saving {
            // Already being written; wait for that save rather than cancelling it.
            savingCompletions.append { completion?() }
            return
        }
        guard let session, isRecording else { completion?(); return }
        phase = .saving
        let pointerLog = PointerLog(events: pointer.stop(), windowFrames: pointer.windowFrames)
        Task {
            do {
                let (duration, clock) = try await session.recorder.stop()
                try saveProject(session, duration: duration, clock: clock, pointerLog: pointerLog)
                self.session = nil
                phase = .idle
                ScreenRecordingModel.shared.endInAppRecording()
                if openStudio { StudioWindowController.open(project: session.project) }
            } catch {
                self.session = nil
                ScreenRecordingModel.shared.endInAppRecording()
                await salvage(session, after: error, pointerLog: pointerLog, openStudio: openStudio)
            }
            completion?()
            let waiting = savingCompletions
            savingCompletions = []
            waiting.forEach { $0() }
        }
    }

    /// What the pointer did, and where a recorded window moved, while recording.
    private struct PointerLog {
        let events: [RawPointerEvent]
        let windowFrames: [CaptureRectChange]
    }

    private func saveProject(_ session: Session, duration: Double, clock: RecordingClock, pointerLog: PointerLog) throws {
        let track = CursorTrackBuilder.build(events: pointerLog.events, clock: clock, captureRect: session.target.captureRect,
                                             rectChanges: pointerLog.windowFrames)
        let metadata = RecordingMetadata(
            id: UUID(), createdAt: session.createdAt, title: RecordingLibrary.title(for: session.createdAt),
            source: session.target.kind, pixelWidth: Int(session.target.pixelSize.width),
            pixelHeight: Int(session.target.pixelSize.height), pointWidth: session.target.pointSize.width,
            pointHeight: session.target.pointSize.height, fps: session.options.fps, duration: duration,
            hasSystemAudio: session.options.systemAudio, hasMicrophone: session.options.microphone)
        try session.project.save(metadata)
        try? session.project.save(track)
        let edit = StudioEdit.initial(duration: duration, track: track, style: settings.studioDefaultStyle)
        try? session.project.save(edit)
    }

    /// What is left of a recording whose save failed.
    private enum Salvage {
        /// Plays, and is saved as a normal project.
        case kept
        /// Plays, but its project couldn't be written (likely the same full disk).
        case unsaved
        /// Nothing that plays.
        case unplayable
    }

    /// The writer or the project write failed. The movie is written in fragments, so what reached
    /// the disk still plays: never delete it. Keep it as a project when that can be written;
    /// otherwise open the movie itself, and the next launch rebuilds its project.
    private func salvage(_ session: Session, after error: Error, pointerLog: PointerLog, openStudio: Bool) async {
        let video = session.project.videoURL
        let result = await keepPartialRecording(session, pointerLog: pointerLog)
        Self.log.error("Recording save failed: \(error.localizedDescription, privacy: .public)")
        switch result {
        case .kept:
            phase = .idle
            IslandFlashCenter.shared.show(L10n.tr("Recording stopped early"),
                                          symbol: "exclamationmark.triangle.fill", tint: .orange)
            NotificationCenterHelper.notify(
                title: L10n.tr("Recording stopped early"),
                body: error.localizedDescription + " " + L10n.tr("What was recorded until then was kept."))
            if openStudio { StudioWindowController.open(project: session.project) }
        case .unsaved:
            phase = .idle
            IslandFlashCenter.shared.show(L10n.tr("Couldn't finish saving the recording"),
                                          symbol: "exclamationmark.triangle.fill", tint: .orange)
            NotificationCenterHelper.notify(
                title: L10n.tr("Couldn't finish saving the recording"),
                body: error.localizedDescription + " "
                    + L10n.tr("The video was kept. Brim adds it to your recordings the next time it starts."))
            if openStudio { await StudioWindowController.open(videoAt: video) }
        case .unplayable:
            Self.discard(session.project)
            report(error, title: L10n.tr("Couldn't save the recording"))
        }
    }

    private func keepPartialRecording(_ session: Session, pointerLog: PointerLog) async -> Salvage {
        let video = session.project.videoURL
        guard FileManager.default.fileExists(atPath: video.path),
              let file = await StudioWindowController.metadata(forVideoAt: video),
              file.duration >= RecordingCleanup.minimumPlayable else { return .unplayable }
        do {
            try saveProject(session, duration: file.duration, clock: session.recorder.clock, pointerLog: pointerLog)
            return .kept
        } catch {
            return .unsaved
        }
    }

    /// A failed recording that doesn't play. With no movie at all the empty folder goes; a movie
    /// that exists is what was recorded, so it goes to the Trash, never away for good. If even
    /// that fails it stays, and the launch sweep trashes it a day later.
    private static func discard(_ project: RecordingProject) {
        let files = FileManager.default
        if files.fileExists(atPath: project.videoURL.path) {
            try? files.trashItem(at: project.folder, resultingItemURL: nil)
        } else {
            try? files.removeItem(at: project.folder)
        }
    }

    private func publishActivity() {
        guard let session else { return }
        let elapsed = session.elapsedBeforePause + (phase == .paused ? 0 : Date().timeIntervalSince(session.activeSince))
        let activity = ScreenRecordingActivity(beganAt: Date().addingTimeInterval(-elapsed), isInApp: true,
                                               pausedElapsed: phase == .paused ? elapsed : nil)
        ScreenRecordingModel.shared.showInAppRecording(activity, handlers: .init(
            stop: { RecordingController.shared.stop() },
            togglePause: { RecordingController.shared.togglePause() }))
    }

    private func finishWithoutRecording() {
        phase = .idle
        barModel = nil
    }

    private func report(_ error: Error, title: String = L10n.tr("Couldn't start the recording")) {
        phase = .idle
        session = nil
        ScreenRecordingModel.shared.endInAppRecording()
        if case ScreenCapturer.CaptureError.permissionDenied = error {
            PermissionsHelper.showScreenRecordingRecovery()
            return
        }
        Self.log.error("Recording failed: \(error.localizedDescription, privacy: .public)")
        IslandFlashCenter.shared.show(title, symbol: "exclamationmark.triangle.fill", tint: .red)
        NotificationCenterHelper.notify(title: title, body: error.localizedDescription)
    }

    // MARK: Menu

    /// The status menu's "Record Screen" / "Stop Recording" item.
    func makeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L10n.tr("Record Screen"), action: #selector(menuAction), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuAction() { toggle() }
}

extension RecordingController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(menuAction) else { return true }
        menuItem.title = isRecording ? L10n.tr("Stop Recording") : L10n.tr("Record Screen")
        let binding = settings.recordScreenShortcut
        menuItem.keyEquivalent = ""
        menuItem.toolTip = binding.isSet ? binding.display : nil
        return phase != .saving && phase != .preparing
    }
}
