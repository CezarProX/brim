import Foundation
import Testing

@testable import Brim

@MainActor
struct PomodoroTimerTests {
  @Test func pomodoroAlternatesFocusAndBreakWithoutCompleting() {
    let model = FocusTimerModel(flashes: nil)
    defer { model.stop() }
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    model.startPomodoro(focusMinutes: 25, breakMinutes: 5, now: start)
    #expect(model.phase == .focus)
    #expect(model.isPomodoro)

    let focusEnd = start.addingTimeInterval(25 * 60)
    model.tick(now: focusEnd)
    #expect(model.phase == .rest)
    #expect(model.completedSessions == 1)
    #expect(!model.completed)
    #expect(model.remaining(at: focusEnd) == 5 * 60)

    model.tick(now: focusEnd.addingTimeInterval(5 * 60))
    #expect(model.phase == .focus)
    #expect(model.remaining(at: focusEnd.addingTimeInterval(5 * 60)) == 25 * 60)
  }

  @Test func wakingFromSleepEndsOnePhaseInsteadOfReplayingEveryMissedOne() {
    let counts = HookCounts()
    let model = FocusTimerModel(
      flashes: nil, hooks: .init(sessionCompleted: { _ in counts.sessions += 1 }, phaseEnded: { counts.chimes += 1 }))
    defer { model.stop() }
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    model.startPomodoro(focusMinutes: 25, breakMinutes: 5, now: start)

    // The lid stayed closed for eight hours; the 1 s ticker fires a few times after wake.
    let wake = start.addingTimeInterval(8 * 3600)
    for second in 0..<20 { model.tick(now: wake.addingTimeInterval(TimeInterval(second))) }

    #expect(counts.sessions == 1)
    #expect(counts.chimes == 1)
    #expect(model.completedSessions == 1)
    #expect(model.phase == .rest)
    #expect(model.remaining(at: wake) == 5 * 60)
  }

  @Test func breaksShowTheEnabledRemindersInTurn() {
    let flashes = IslandFlashCenter()
    let model = FocusTimerModel(flashes: flashes, reminders: { [.eyes, .stretch] })
    defer { model.stop() }
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    model.startPomodoro(focusMinutes: 25, breakMinutes: 5, now: start)
    var now = start
    var shown: [String] = []
    for _ in 0..<3 {
      now = now.addingTimeInterval(25 * 60)
      model.tick(now: now)
      shown.append(flashes.current?.symbol ?? "")
      now = now.addingTimeInterval(5 * 60)
      model.tick(now: now)
      #expect(flashes.current?.symbol == "hourglass")
    }
    #expect(shown == ["eye", "figure.stand", "eye"])
  }

  @Test func breakWithoutRemindersKeepsBreakTime() {
    let flashes = IslandFlashCenter()
    let model = FocusTimerModel(flashes: flashes)
    defer { model.stop() }
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    model.startPomodoro(focusMinutes: 25, breakMinutes: 5, now: start)
    model.tick(now: start.addingTimeInterval(25 * 60))
    #expect(flashes.current?.title == "Break time")
    #expect(flashes.current?.symbol == "cup.and.saucer.fill")
  }

  @Test func plainTimerAcceptsLongDurationsFromTheDial() {
    let model = FocusTimerModel(flashes: nil)
    defer { model.stop() }
    model.start(minutes: 290)
    #expect(model.duration == 290 * 60)
    #expect(!model.isPomodoro)
    model.start(minutes: 5_000)
    #expect(model.duration == 600 * 60)
  }
}

struct TimerDialMathTests {
  @Test func draggingLeftAddsMinutesAndClampsToRange() {
    #expect(TimerDialMath.minutes(from: 25, translation: -9 * 5, range: 1...600) == 30)
    #expect(TimerDialMath.minutes(from: 25, translation: 9 * 3, range: 1...600) == 22)
    #expect(TimerDialMath.minutes(from: 3, translation: 900, range: 1...600) == 1)
    #expect(TimerDialMath.minutes(from: 598, translation: -900, range: 1...600) == 600)
  }

  @Test func labelsHoursLikeTheClockApp() {
    #expect(TimerDialMath.label(minutes: 25) == "25:00")
    #expect(TimerDialMath.label(minutes: 290) == "4:50:00")
  }
}

@MainActor
private final class HookCounts {
  var sessions = 0
  var chimes = 0
}

struct PomodoroReminderRotationTests {
  @Test func noneEnabledShowsNoReminder() {
    #expect(PomodoroReminder.next(after: nil, enabled: []) == nil)
    #expect(PomodoroReminder.next(after: .water, enabled: []) == nil)
  }

  @Test func walksTheEnabledOnesInOrderAndWraps() {
    let all = Set(PomodoroReminder.allCases)
    #expect(PomodoroReminder.next(after: nil, enabled: all) == .eyes)
    #expect(PomodoroReminder.next(after: .eyes, enabled: all) == .water)
    #expect(PomodoroReminder.next(after: .water, enabled: all) == .stretch)
    #expect(PomodoroReminder.next(after: .stretch, enabled: all) == .eyes)
  }

  @Test func skipsDisabledOnesAndRepeatsASingleOne() {
    #expect(PomodoroReminder.next(after: .eyes, enabled: [.eyes, .stretch]) == .stretch)
    #expect(PomodoroReminder.next(after: .stretch, enabled: [.eyes, .stretch]) == .eyes)
    #expect(PomodoroReminder.next(after: .water, enabled: [.water]) == .water)
  }

  @Test func aReminderTurnedOffMidSessionHandsOverToTheNextOne() {
    // The last break showed water, which has since been turned off: carry on after it.
    #expect(PomodoroReminder.next(after: .water, enabled: [.eyes, .stretch]) == .stretch)
  }

  @Test func eachReminderHasItsSymbolAndOwnSettingsKey() {
    #expect(PomodoroReminder.allCases.map(\.symbol) == ["eye", "drop.fill", "figure.stand"])
    #expect(Set(PomodoroReminder.allCases.map(\.settingsKey)).count == PomodoroReminder.allCases.count)
  }
}
