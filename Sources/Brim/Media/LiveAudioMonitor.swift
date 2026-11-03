import Foundation

/// Owns the process tap while the live visualizer is wanted, smooths its levels with
/// springs at ~30 Hz and hands them to layer-backed bar views (never through SwiftUI state,
/// so the notch hosting view is not re-laid out for every frame).
@MainActor
final class LiveAudioMonitor {
  static let shared = LiveAudioMonitor()
  enum Status: Equatable { case off, starting, live, silent, unavailable }

  private(set) var status: Status = .off
  /// True once real audio has been seen recently; views fall back to the synthetic wave otherwise.
  var isLive: Bool { status == .live }
  private var observers: [UUID: ([Float]?) -> Void] = [:]
  private var timer: Timer?
  private var tapBox: Any?
  private var values = [Float](repeating: 0, count: 6)
  private var velocities = [Float](repeating: 0, count: 6)
  private var lastLoud = Date.distantPast
  private var activeBundle: String?
  /// The player whose audio is wanted (setting on, playing); nil when nothing should be tapped.
  private var wantedBundle: String?
  private var retryAt = Date.distantPast
  private var retryTimer: Timer?
  private var idleStop: Timer?
  private let silenceGrace: TimeInterval = 2.5
  /// A pause, or the waveform leaving the screen, keeps the tap this long: Play right after does not
  /// rebuild the Core Audio tap and aggregate device on the main thread.
  private let idleGrace: TimeInterval = 15

  /// Call whenever the playing source, play state or the setting changes.
  func update(bundleID: String?, isPlaying: Bool, enabled: Bool) {
    guard enabled, let bundleID, #available(macOS 14.2, *) else { return stop() }
    guard isPlaying else {
      wantedBundle = nil
      retryTimer?.invalidate()
      retryTimer = nil
      scheduleIdleStop()
      return
    }
    wantedBundle = bundleID
    ensureTap()
  }

  func stop() {
    wantedBundle = nil
    teardown()
  }

  /// Starts the tap when a playing source is wanted and a waveform is listening.
  private func ensureTap() {
    guard let bundleID = wantedBundle, !observers.isEmpty else { return scheduleIdleStop() }
    idleStop?.invalidate()
    idleStop = nil
    if activeBundle == bundleID, timer != nil { return }
    guard Date() >= retryAt else { return scheduleRetry() }
    startTap(bundleID: bundleID)
  }

  /// A failed start is tried again on its own, not only when the next track publish happens.
  private func scheduleRetry() {
    guard retryTimer == nil else { return }
    let retry = Timer(timeInterval: max(0.1, retryAt.timeIntervalSinceNow), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.retryTimer = nil
        self?.ensureTap()
      }
    }
    RunLoop.main.add(retry, forMode: .common)
    retryTimer = retry
  }

  private func scheduleIdleStop() {
    guard timer != nil else { return teardown() }
    guard idleStop == nil else { return }
    let pending = Timer(timeInterval: idleGrace, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.idleStop = nil
        if self.wantedBundle == nil || self.observers.isEmpty { self.teardown() }
      }
    }
    RunLoop.main.add(pending, forMode: .common)
    idleStop = pending
  }

  private func teardown() {
    retryTimer?.invalidate()
    retryTimer = nil
    idleStop?.invalidate()
    idleStop = nil
    timer?.invalidate()
    timer = nil
    if #available(macOS 14.2, *) { (tapBox as? LiveAudioTap)?.stop() }
    tapBox = nil
    activeBundle = nil
    let wasLive = status != .off
    status = .off
    values = values.map { _ in 0 }
    velocities = velocities.map { _ in 0 }
    if wasLive { notify(nil) }
  }

  func addObserver(_ handler: @escaping ([Float]?) -> Void) -> UUID {
    let id = UUID()
    observers[id] = handler
    ensureTap()
    return id
  }

  /// With no waveform on screen nobody sees the levels, so the tap stops after the grace period.
  func removeObserver(_ id: UUID) {
    observers.removeValue(forKey: id)
    if observers.isEmpty { scheduleIdleStop() }
  }

  private func notify(_ levels: [Float]?) { observers.values.forEach { $0(levels) } }

  private func startTap(bundleID: String) {
    guard #available(macOS 14.2, *) else { return }
    teardown()
    status = .starting
    let tap = LiveAudioTap()
    guard tap.start(bundleID: bundleID) else {
      status = .unavailable
      retryAt = Date().addingTimeInterval(20)   // app may not be producing audio yet, or access is denied
      scheduleRetry()
      return
    }
    tapBox = tap
    activeBundle = bundleID
    lastLoud = Date()
    let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func tick() {
    guard #available(macOS 14.2, *), let tap = tapBox as? LiveAudioTap else { return }
    let raw = tap.levels
    if (raw.max() ?? 0) > 0.03 { lastLoud = Date() }
    let loud = Date().timeIntervalSince(lastLoud) < silenceGrace
    let next: Status = loud ? .live : .silent
    if next != status {
      status = next
      if next == .silent { notify(nil); return }
    }
    guard status == .live else { return }
    for index in values.indices {
      let target = index < raw.count ? raw[index] : 0
      (values[index], velocities[index]) = VisualizerMath.springStep(
        value: values[index], velocity: velocities[index], target: target, dt: 1.0 / 30)
    }
    notify(values)
  }
}
