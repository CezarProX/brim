import Foundation

@MainActor
final class FocusTimerModel: ObservableObject {
  enum Phase: Equatable { case focus, rest }

  static let shared = FocusTimerModel(
    flashes: .shared, autoStartNext: { AppSettings.shared.pomodoroAutoStart },
    reminders: { AppSettings.shared.pomodoroReminders }, hooks: .live)
  /// The dial picks up to ten hours.
  static let maximumMinutes = 600
  @Published private(set) var deadline: Date?
  @Published private(set) var pausedRemaining: TimeInterval?
  @Published private(set) var duration: TimeInterval = 25 * 60
  @Published private(set) var completed = false
  @Published private(set) var phase: Phase = .focus
  @Published private(set) var isPomodoro = false
  @Published private(set) var completedSessions = 0
  private var focusLength: TimeInterval = 25 * 60
  private var restLength: TimeInterval = 5 * 60
  private var ticker: Timer?
  /// Where phase changes are announced; only the app-wide timer announces.
  private let flashes: IslandFlashCenter?
  /// Whether the next Pomodoro phase starts by itself; off waits, paused, for Play.
  private let autoStartNext: () -> Bool
  /// Break reminders turned on in Settings; each break flash carries the next one in turn.
  private let reminders: () -> Set<PomodoroReminder>
  /// The reminder the last break showed. Kept across sessions so the turn continues.
  private(set) var lastReminder: PomodoroReminder?
  /// Side effects of a Pomodoro: counting sessions, the end chime, ambient noise.
  struct Hooks {
    var sessionCompleted: @MainActor (Date) -> Void = { _ in }
    var phaseEnded: @MainActor () -> Void = {}
    var ambient: @MainActor (Bool) -> Void = { _ in }

    @MainActor static var live: Hooks {
      Hooks(
        sessionCompleted: { FocusSessionStore.shared.recordSession(at: $0) },
        phaseEnded: { PomodoroEndSound.current.play() },
        ambient: { AmbientSoundPlayer.shared.play($0 ? AmbientSound.current : .off) })
    }
  }
  private let hooks: Hooks
  var isActive: Bool { deadline != nil || pausedRemaining != nil || completed }
  var isPaused: Bool { pausedRemaining != nil }

  init(
    flashes: IslandFlashCenter? = nil, autoStartNext: @escaping () -> Bool = { true },
    reminders: @escaping () -> Set<PomodoroReminder> = { [] }, hooks: Hooks = Hooks()
  ) {
    self.flashes = flashes
    self.autoStartNext = autoStartNext
    self.reminders = reminders
    self.hooks = hooks
  }

  /// Ambient noise plays only while a focus phase is actually counting down.
  private func syncAmbient() {
    hooks.ambient(isPomodoro && phase == .focus && deadline != nil)
  }

  func remaining(at now: Date = .now) -> TimeInterval {
    pausedRemaining ?? max(0, deadline?.timeIntervalSince(now) ?? 0)
  }

  func start(minutes: Int, now: Date = .now) {
    isPomodoro = false
    phase = .focus
    completedSessions = 0
    begin(TimeInterval(min(Self.maximumMinutes, max(1, minutes)) * 60), now: now)
  }

  /// Alternates focus and rest intervals until stopped.
  func startPomodoro(focusMinutes: Int = 25, breakMinutes: Int = 5, now: Date = .now) {
    focusLength = TimeInterval(min(PomodoroTapeMath.range.upperBound, max(1, focusMinutes)) * 60)
    restLength = TimeInterval(min(60, max(1, breakMinutes)) * 60)
    isPomodoro = true
    phase = .focus
    completedSessions = 0
    begin(focusLength, now: now)
  }

  private func begin(_ length: TimeInterval, now: Date) {
    duration = length
    pausedRemaining = nil
    completed = false
    deadline = now.addingTimeInterval(length)
    startTicker()
    syncAmbient()
  }

  private func startTicker() {
    ticker?.invalidate()
    ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }

  func pause(now: Date = .now) {
    guard deadline != nil else { return }
    let seconds = remaining(at: now)
    if seconds <= 0 {
      tick(now: now)
      return
    }
    pausedRemaining = seconds
    deadline = nil
    ticker?.invalidate()
    ticker = nil
    syncAmbient()
  }

  func resume(now: Date = .now) {
    guard let pausedRemaining else { return }
    deadline = now.addingTimeInterval(pausedRemaining)
    self.pausedRemaining = nil
    startTicker()
    syncAmbient()
  }

  func tick(now: Date = .now) {
    guard let deadline, deadline <= now else { return }
    if isPomodoro {
      if phase == .focus {
        completedSessions += 1
        hooks.sessionCompleted(deadline)
      }
      hooks.phaseEnded()
      phase = phase == .focus ? .rest : .focus
      let length = phase == .focus ? focusLength : restLength
      // Back-to-back phases chain from the old deadline so they keep time. After a sleep longer than the
      // next phase, start it from now: replaying every missed phase would chime and log sessions per tick.
      begin(length, now: now.timeIntervalSince(deadline) >= length ? now : deadline)
      if !autoStartNext() { holdForPlay() }
      announcePhase()
      return
    }
    self.deadline = nil
    completed = true
    ticker?.invalidate()
    ticker = nil
    hooks.phaseEnded()
    flashes?.show("Timer done", symbol: "checkmark.circle.fill", tint: .orange)
  }

  /// The flash for the phase that just began. A break shows the next enabled reminder instead of
  /// the plain "Break time", and stays up a little longer so it can be read.
  private func announcePhase() {
    guard phase == .rest else {
      flashes?.show(L10n.tr("Back to focus"), symbol: "hourglass", tint: .orange)
      return
    }
    guard let reminder = PomodoroReminder.next(after: lastReminder, enabled: reminders()) else {
      flashes?.show(L10n.tr("Break time"), symbol: "cup.and.saucer.fill", tint: .orange)
      return
    }
    lastReminder = reminder
    flashes?.show(
      L10n.tr(reminder.title), symbol: reminder.symbol, tint: .orange, duration: 5,
      detail: L10n.tr(reminder.detail), shortTitle: L10n.tr(reminder.shortTitle))
  }

  /// Leaves the freshly begun phase paused at its full length until the user presses Play.
  private func holdForPlay() {
    pausedRemaining = duration
    deadline = nil
    ticker?.invalidate()
    ticker = nil
    syncAmbient()
  }

  func stop() {
    ticker?.invalidate()
    ticker = nil
    deadline = nil
    pausedRemaining = nil
    completed = false
    isPomodoro = false
    phase = .focus
    completedSessions = 0
    syncAmbient()
  }
}
