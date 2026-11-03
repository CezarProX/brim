import Foundation

/// A wellness nudge a Pomodoro break can carry (Settings > Pomodoro > Break reminders).
/// Each break shows at most one, taking turns through the ones turned on.
enum PomodoroReminder: String, CaseIterable, Identifiable {
  case eyes, water, stretch

  var id: String { rawValue }

  /// The Settings toggle and the flash card title. English keys, translated through `L10n`.
  var title: String {
    switch self {
    case .eyes: "Rest your eyes"
    case .water: "Drink some water"
    case .stretch: "Stand up and stretch"
    }
  }

  /// Fits the notch wing.
  var shortTitle: String {
    switch self {
    case .eyes: "Rest your eyes"
    case .water: "Drink water"
    case .stretch: "Stretch"
    }
  }

  var detail: String {
    switch self {
    case .eyes: "Look 20 feet away for 20 seconds"
    case .water: "Have a glass before you go on"
    case .stretch: "Get up and move for a minute"
    }
  }

  var symbol: String {
    switch self {
    case .eyes: "eye"
    case .water: "drop.fill"
    case .stretch: "figure.stand"
    }
  }

  /// UserDefaults key of its toggle: pomodoroReminderEyes, pomodoroReminderWater, pomodoroReminderStretch.
  var settingsKey: String { "pomodoroReminder" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  /// The reminder for the break after the one that showed `last`: the next enabled one in declaration
  /// order, wrapping around, so consecutive breaks differ. nil when none is enabled.
  static func next(after last: PomodoroReminder?, enabled: Set<PomodoroReminder>) -> PomodoroReminder? {
    let order = allCases
    let start = last.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
    return order.indices.lazy.map { order[(start + $0) % order.count] }.first { enabled.contains($0) }
  }
}
