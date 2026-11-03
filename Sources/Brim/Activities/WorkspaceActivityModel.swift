import AppKit
import ApplicationServices

/// Observe only app identity and system events; never infer AI token usage from a running app.
@MainActor
final class WorkspaceActivityModel: ObservableObject {
  static let shared = WorkspaceActivityModel()
  @Published private(set) var appName = ""
  @Published private(set) var appIcon: NSImage?
  @Published private(set) var appURL: URL?
  @Published private(set) var systemTitle = ""
  @Published private(set) var systemSymbol = "capslock.fill"
  @Published private(set) var systemValue: Double?
  @Published private(set) var systemUntil = Date.distantPast
  private var observer: NSObjectProtocol?
  private var timer: Timer?
  private var capsMonitors: [Any] = []
  private var started = false
  private var lastCaps: Bool?
  var workspaceEnabled: Bool { AppSettings.shared.workspaceActivityEnabled }
  var systemEnabled: Bool { AppSettings.shared.systemActivityEnabled }

  func setWorkspaceEnabled(_ enabled: Bool) {
    objectWillChange.send()
    AppSettings.shared.workspaceActivityEnabled = enabled
    if enabled { updateApp() }
    if started { configureObservation() }
  }

  func setSystemEnabled(_ enabled: Bool) {
    objectWillChange.send()
    AppSettings.shared.systemActivityEnabled = enabled
    lastCaps = nil
    if !enabled { systemUntil = .distantPast }
    if started { configureObservation() }
  }

  func start() {
    guard !started else { return }
    started = true
    updateApp()
    configureObservation()
  }

  private func configureObservation() {
    if workspaceEnabled, observer == nil {
      observer = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification,
        object: nil, queue: .main
      ) { [weak self] _ in Task { @MainActor in self?.updateApp() } }
    } else if !workspaceEnabled, let observer {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      self.observer = nil
    }
    if !systemEnabled { stopWatchingCaps() }
    guard systemEnabled, timer == nil, capsMonitors.isEmpty else { return }
    lastCaps = NSEvent.modifierFlags.contains(.capsLock)
    // A modifier monitor costs nothing while idle, but seeing keys outside Brim needs Accessibility;
    // without it, Caps Lock is checked twice a second instead.
    if AXIsProcessTrusted() {
      let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
        let caps = event.modifierFlags.contains(.capsLock)
        Task { @MainActor in self?.capsChanged(caps) }
      }
      let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
        let caps = event.modifierFlags.contains(.capsLock)
        Task { @MainActor in self?.capsChanged(caps) }
        return event
      }
      capsMonitors = [global, local].compactMap { $0 }
      return
    }
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self, AppSettings.shared.systemActivityEnabled else { return }
        self.capsChanged(NSEvent.modifierFlags.contains(.capsLock))
      }
    }
    timer?.tolerance = 0.2
  }

  private func stopWatchingCaps() {
    timer?.invalidate()
    timer = nil
    capsMonitors.forEach(NSEvent.removeMonitor)
    capsMonitors = []
  }

  func stop() {
    started = false
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    observer = nil
    stopWatchingCaps()
  }

  private func updateApp() {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier != Bundle.main.bundleIdentifier
    else { return }
    appName = app.localizedName ?? "Application"
    appIcon = app.icon
    appURL = app.bundleURL
  }

  private func capsChanged(_ enabled: Bool) {
    defer { lastCaps = enabled }
    guard AppSettings.shared.systemActivityEnabled, let lastCaps, lastCaps != enabled else {
      return
    }
    systemTitle = enabled ? "Caps Lock on" : "Caps Lock off"
    systemSymbol = "capslock.fill"
    systemValue = nil
    systemUntil = .now.addingTimeInterval(2)
    IslandFlashCenter.shared.show(
      enabled ? "On" : "Off", symbol: enabled ? "capslock.fill" : "capslock",
      tint: enabled ? .green : .white)
  }
}
