import AppKit
import Combine
import CoreAudio
import OSLog

/// Names the app behind the microphone indicator and keeps today's camera and microphone use.
///
/// - The on/off signal is `SystemSignalsMonitor` (the same one the island's indicator follows), so
///   nothing here runs while both are off, and nothing is polled while the indicator setting is off.
/// - While the microphone is on and the indicator shown: Core Audio's process list is read again when it changes (a listener)
///   and every 3 s, because per-process "is running input" posts no notification (checked on macOS 26).
/// - The camera has no public per-app signal, so camera time is kept without an app name.
/// - The file holds only app bundle id, name, sensor, start and end; it is emptied at midnight.
@MainActor
final class PrivacyLedgerModel: ObservableObject {
  static let shared = PrivacyLedgerModel()
  @Published private(set) var ledger = PrivacyLedger()
  /// When the microphone turned on, for the row shown when no app can be named.
  @Published private(set) var microphoneSince: Date?

  static let recheckInterval: TimeInterval = 3
  private nonisolated static let log = Logger(subsystem: "io.github.cezarprox.brim", category: "privacy-ledger")
  private let fileURL: URL?
  private let lister: AudioProcessListing
  private let signals: SystemSignalsMonitor
  private let resolveApp: (String) -> (bundleID: String, name: String)?
  private let remembers: () -> Bool
  private let watches: () -> Bool
  private let ownBundleID = Bundle.main.bundleIdentifier
  private let queue = DispatchQueue(label: "brim.privacy-ledger", qos: .utility)
  private var subscriptions = Set<AnyCancellable>()
  private var recheck: Timer?
  private var processListener: AudioObjectPropertyListenerBlock?
  private var reading = false
  private var started = false

  init(
    fileURL: URL? = PrivacyLedgerModel.defaultFileURL, lister: AudioProcessListing = CoreAudioProcessLister(),
    signals: SystemSignalsMonitor? = nil,
    resolveApp: @escaping (String) -> (bundleID: String, name: String)? = PrivacyLedgerModel.runningApp,
    // Nothing is kept while the indicator itself is off: there would be nowhere to see it.
    remembers: @escaping () -> Bool = { AppSettings.shared.hudPrivacyIndicator && AppSettings.shared.hudPrivacyLedger },
    // Naming the apps is for the indicator: with it off there is nothing to name them in.
    watches: @escaping () -> Bool = { AppSettings.shared.hudPrivacyIndicator }
  ) {
    self.fileURL = fileURL
    self.lister = lister
    self.signals = signals ?? .shared
    self.resolveApp = resolveApp
    self.remembers = remembers
    self.watches = watches
  }

  // MARK: What the island shows

  var liveMicrophone: [PrivacySession] {
    ledger.live.filter { $0.device == .microphone }.sorted { $0.start < $1.start }
  }
  var liveCamera: PrivacySession? { ledger.live.first { $0.device == .camera } }
  func earlier(now: Date = .now) -> [PrivacyUsage] { ledger.earlier(now: now) }

  /// Seeds the ledger without hardware, for previews and render tests.
  func preview(_ ledger: PrivacyLedger, microphoneSince: Date? = nil) {
    self.ledger = ledger
    self.microphoneSince = microphoneSince
  }

  // MARK: Lifecycle

  func start() {
    guard !started else { return }
    started = true
    if remembers() {
      ledger = PrivacyLedger(sessions: load())
    } else if let fileURL {
      try? FileManager.default.removeItem(at: fileURL)
    }
    ledger.keepOnly(since: Calendar.current.startOfDay(for: .now))
    signals.$microphoneInUse.removeDuplicates().sink { [weak self] on in
      Task { @MainActor in self?.microphoneChanged(on) }
    }.store(in: &subscriptions)
    signals.$cameraInUse.removeDuplicates().sink { [weak self] on in
      Task { @MainActor in self?.apply(on ? [.camera] : [], to: .camera) }
    }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.newDay() }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
      .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
      .sink { [weak self] _ in self?.settingsChanged() }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
      .sink { [weak self] _ in self?.finish() }.store(in: &subscriptions)
  }

  /// The setting changed. Off forgets everything already kept (memory and file); live rows stay.
  func setRemembers(_ on: Bool) {
    guard !on else { return }
    ledger = PrivacyLedger(sessions: ledger.live)
    if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
  }

  // MARK: Microphone

  private func microphoneChanged(_ on: Bool) {
    microphoneSince = on ? .now : nil
    watchMicrophone(on && watches())
  }

  /// The indicator was turned on or off during a call: start or stop naming the apps.
  private func settingsChanged() {
    let wanted = signals.microphoneInUse && watches()
    if wanted != (recheck != nil) { watchMicrophone(wanted) }
  }

  private func watchMicrophone(_ watch: Bool) {
    if watch {
      watchProcessList()
      recheck?.invalidate()
      recheck = Timer.scheduledTimer(withTimeInterval: Self.recheckInterval, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.readMicrophone() }
      }
      recheck?.tolerance = 1
      readMicrophone()
    } else {
      recheck?.invalidate()
      recheck = nil
      unwatchProcessList()
      apply([], to: .microphone)
    }
  }

  private func readMicrophone() {
    guard !reading else { return }
    reading = true
    let lister = lister
    queue.async { [weak self] in
      let processes = lister.processes()
      Task { @MainActor in
        guard let self else { return }
        self.reading = false
        guard self.signals.microphoneInUse, self.recheck != nil else { return }
        let clients = MicrophoneAttribution.clients(from: processes, own: self.ownBundleID, app: self.resolveApp)
        self.apply(clients, to: .microphone)
      }
    }
  }

  /// A process registering with Core Audio (an app opening its microphone) reads again at once.
  private func watchProcessList() {
    guard processListener == nil else { return }
    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      Task { @MainActor in self?.readMicrophone() }
    }
    var address = CoreAudioProperty.address(kAudioHardwarePropertyProcessObjectList)
    if AudioObjectAddPropertyListenerBlock(CoreAudioProperty.system, &address, queue, listener) == noErr {
      processListener = listener
    }
  }

  private func unwatchProcessList() {
    guard let listener = processListener else { return }
    var address = CoreAudioProperty.address(kAudioHardwarePropertyProcessObjectList)
    AudioObjectRemovePropertyListenerBlock(CoreAudioProperty.system, &address, queue, listener)
    processListener = nil
  }

  // MARK: Ledger

  private func apply(_ clients: Set<PrivacyClient>, to device: PrivacyDevice, now: Date = .now) {
    var next = ledger
    let ended = next.update(device, clients: clients, now: now)
    let remembering = remembers()
    if !remembering { next = PrivacyLedger(sessions: next.live) }
    if next != ledger { ledger = next }
    if ended && remembering { save() }
  }

  private func newDay() {
    ledger.keepOnly(since: Calendar.current.startOfDay(for: .now))
    save()
  }

  /// On quit the write must finish before AppKit exits, so it waits here.
  private func finish() {
    ledger.endAll(now: .now)
    save(waiting: true)
  }

  // MARK: File

  nonisolated static let defaultFileURL: URL? = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
    .appendingPathComponent("Brim/PrivacyLedger.json")

  /// Finished sessions from today; one left open by a crash has no honest end and is dropped.
  private func load() -> [PrivacySession] {
    guard let fileURL, let data = try? Data(contentsOf: fileURL),
      let sessions = try? JSONDecoder().decode([PrivacySession].self, from: data)
    else { return [] }
    return sessions.filter { !$0.isLive }
  }

  private func save(waiting: Bool = false) {
    guard remembers(), let fileURL else { return }
    let finished = ledger.sessions.filter { !$0.isLive }
    let write: @Sendable () -> Void = {
      do {
        try FileManager.default.createDirectory(
          at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(finished).write(to: fileURL, options: [.atomic])
      } catch {
        // Nothing the user can act on: the ledger still works in memory for today.
        Self.log.error("Privacy ledger not saved: \(error.localizedDescription, privacy: .public)")
      }
    }
    if waiting { queue.sync(execute: write) } else { queue.async(execute: write) }
  }

  // MARK: Apps

  /// A running app the user would recognise (a regular or menu-bar app), matched without letter case.
  nonisolated static func runningApp(_ bundleID: String) -> (bundleID: String, name: String)? {
    let wanted = bundleID.lowercased()
    guard
      let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.bundleIdentifier?.lowercased() == wanted && $0.activationPolicy != .prohibited
      }), let id = app.bundleIdentifier
    else { return nil }
    return (id, app.localizedName ?? AudioControlModel.resolveAppName(id))
  }
}
