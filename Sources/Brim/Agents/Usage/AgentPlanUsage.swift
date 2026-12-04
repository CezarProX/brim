import Foundation

/// One plan window an agent reports about itself: how much of it is spent and when it starts over.
struct AgentUsageWindow: Equatable {
  enum Kind: Equatable {
    case fiveHour, weekly
    case other(minutes: Int)

    init(minutes: Int) {
      switch minutes {
      case 300: self = .fiveHour
      case 10080: self = .weekly
      default: self = .other(minutes: minutes)
      }
    }
  }

  let kind: Kind
  /// 0...1 of the window spent.
  let usedFraction: Double
  let resetsAt: Date?

  init(kind: Kind, usedFraction: Double, resetsAt: Date?) {
    self.kind = kind
    self.usedFraction = min(1, max(0, usedFraction))
    self.resetsAt = resetsAt
  }

  var remainingFraction: Double { 1 - usedFraction }
  /// Rounded down, so a nearly spent window never reads as more than it has.
  var remainingPercent: Int { Int((remainingFraction * 100 + 1e-9).rounded(.down)) }
  var isExhausted: Bool { usedFraction >= 1 }

  func hasReset(now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }
}

/// Everything an agent told Brim about its plan limits in one read.
struct AgentPlanUsage: Equatable {
  var windows: [AgentUsageWindow]
  /// Banked resets the account can spend (Codex). Nil when the agent has no such thing.
  var resetCredits: Int?

  init(windows: [AgentUsageWindow], resetCredits: Int? = nil) {
    self.windows = windows
    self.resetCredits = resetCredits
  }

  var fiveHour: AgentUsageWindow? { windows.first { $0.kind == .fiveHour } }
  var weekly: AgentUsageWindow? { windows.first { $0.kind == .weekly } }

  /// The window closest to its limit: the one that stops the agent first.
  var tightest: AgentUsageWindow? {
    windows.min { $0.remainingFraction < $1.remainingFraction }
  }

  /// When out of a limit, the spent window that ends last: the agent is blocked until then.
  var blocking: AgentUsageWindow? {
    windows.filter(\.isExhausted).max { ($0.resetsAt ?? .distantPast) < ($1.resetsAt ?? .distantPast) }
  }

  /// Without the windows whose reset has passed: their percentage describes a window that is gone.
  func current(now: Date) -> AgentPlanUsage {
    AgentPlanUsage(windows: windows.filter { !$0.hasReset(now: now) }, resetCredits: resetCredits)
  }

  func hasPassedReset(now: Date) -> Bool { windows.contains { $0.hasReset(now: now) } }

  /// The compact ring's reading: the used share of the tightest live window.
  func reading(now: Date) -> UsageReading? {
    guard let window = current(now: now).tightest else { return nil }
    return UsageReading(fraction: window.usedFraction, resetsAt: window.resetsAt)
  }
}

/// Where an agent's usage stands for the hub.
enum AgentUsageState: Equatable {
  /// Live usage is switched off, so Brim has not asked.
  case off
  case loading
  /// The agent's own sign-in is missing or expired.
  case signedOut
  /// Claude Code's sign-in is only in the Keychain, and the user has not connected Brim to it yet.
  case needsConnect
  /// Asked, but no answer; the message says why.
  case unavailable(String)
  case ready(AgentPlanUsage)
}

/// The copy around usage. Calendar and locale are parameters so tests can pin them.
enum AgentUsageFormat {
  static func left(_ window: AgentUsageWindow) -> String {
    L10n.tr("%lld%% left", window.remainingPercent)
  }

  /// "1 hr 11 min", "2 d 3 hr", "1 min". Rounded up to the minute; never "0 min".
  static func duration(until date: Date, now: Date) -> String {
    let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    let days = minutes / 1440
    let hours = (minutes % 1440) / 60
    let rest = minutes % 60
    if days > 0 { return hours == 0 ? L10n.tr("%lld d", days) : L10n.tr("%lld d %lld hr", days, hours) }
    if hours > 0 { return rest == 0 ? L10n.tr("%lld hr", hours) : L10n.tr("%lld hr %lld min", hours, rest) }
    return L10n.tr("%lld min", rest)
  }

  /// "16:30" today, "Sat 16:30" within the week, "12 Dec at 16:30" further out.
  static func resetTime(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = locale
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    let template = days == 0 ? "jmm" : (0..<7).contains(days) ? "EEEjmm" : "dMMMjmm"
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter.string(from: date)
  }
}

/// What one agent's ring shows.
struct AgentUsageRingModel: Equatable {
  enum Style: Equatable {
    /// A ring filled to what is left.
    case ring(remaining: Double)
    /// A limit is spent: the ring goes dark red.
    case exhausted
    /// Nothing to show: a dotted ring.
    case empty
  }

  let style: Style
  let caption: String
  /// The caption is a countdown to a reset, shown in red.
  let alert: Bool

  init(style: Style, caption: String, alert: Bool) {
    self.style = style
    self.caption = caption
    self.alert = alert
  }

  init(state: AgentUsageState, now: Date) {
    switch state {
    case .off: self.init(style: .empty, caption: L10n.tr("Set up"), alert: false)
    case .loading: self.init(style: .empty, caption: L10n.tr("Checking…"), alert: false)
    case .signedOut: self.init(style: .empty, caption: L10n.tr("Sign in"), alert: false)
    case .needsConnect: self.init(style: .empty, caption: L10n.tr("Connect"), alert: false)
    case .unavailable: self.init(style: .empty, caption: L10n.tr("Unavailable"), alert: false)
    case .ready(let usage):
      let live = usage.current(now: now)
      if let blocking = live.blocking {
        let caption = blocking.resetsAt.map { AgentUsageFormat.duration(until: $0, now: now) } ?? L10n.tr("Limit reached")
        self.init(style: .exhausted, caption: caption, alert: true)
      } else if let tightest = live.tightest {
        self.init(style: .ring(remaining: tightest.remainingFraction), caption: AgentUsageFormat.left(tightest), alert: false)
      } else {
        self.init(style: .empty, caption: L10n.tr("No limits"), alert: false)
      }
    }
  }
}

/// The line under the rings for the selected agent: one bar per window and when the tightest resets.
struct AgentUsageDetail: Equatable {
  struct Row: Equatable {
    let title: String
    let remaining: Double
    let caption: String
    let exhausted: Bool
  }

  let rows: [Row]
  let resetsAt: Date?
  let canUseReset: Bool

  init(usage: AgentPlanUsage, now: Date) {
    let live = usage.current(now: now)
    rows = [live.fiveHour.map { (L10n.tr("5-hour limit"), $0) }, live.weekly.map { (L10n.tr("Weekly"), $0) }]
      .compactMap { $0 }
      .map { title, window in
        Row(title: title, remaining: window.remainingFraction, caption: AgentUsageFormat.left(window), exhausted: window.isExhausted)
      }
    resetsAt = (live.blocking ?? live.tightest)?.resetsAt
    canUseReset = (usage.resetCredits ?? 0) > 0
  }
}
