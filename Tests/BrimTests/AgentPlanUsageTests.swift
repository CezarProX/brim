import Foundation
import Testing

@testable import Brim

/// Plan windows, the ring's states and the copy around them. `now`, calendar and locale are pinned.
struct AgentPlanUsageTests {
  private let now = Date(timeIntervalSince1970: 1_796_300_000)  // Thu 2026-12-03 12:13 UTC
  private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  private func window(_ kind: AgentUsageWindow.Kind, used: Double, resetsIn: TimeInterval?) -> AgentUsageWindow {
    AgentUsageWindow(kind: kind, usedFraction: used, resetsAt: resetsIn.map { now.addingTimeInterval($0) })
  }

  // MARK: Maths

  @Test func remainingIsTheUnusedShareRoundedDown() {
    #expect(window(.fiveHour, used: 0.07, resetsIn: 3600).remainingPercent == 93)
    #expect(window(.weekly, used: 0.29, resetsIn: 3600).remainingPercent == 71)
    // 0.4% left is not "0% left": that would read as exhausted.
    #expect(window(.weekly, used: 0.996, resetsIn: 3600).remainingPercent == 0)
    #expect(!window(.weekly, used: 0.996, resetsIn: 3600).isExhausted)
    #expect(window(.weekly, used: 1, resetsIn: 3600).isExhausted)
  }

  @Test func usedFractionIsClamped() {
    #expect(window(.fiveHour, used: 1.4, resetsIn: nil).usedFraction == 1)
    #expect(window(.fiveHour, used: -0.2, resetsIn: nil).usedFraction == 0)
  }

  @Test func windowKindComesFromItsLength() {
    #expect(AgentUsageWindow.Kind(minutes: 300) == .fiveHour)
    #expect(AgentUsageWindow.Kind(minutes: 10080) == .weekly)
    #expect(AgentUsageWindow.Kind(minutes: 60) == .other(minutes: 60))
  }

  @Test func tightestIsTheWindowWithLeastLeft() {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 0.07, resetsIn: 3600), window(.weekly, used: 0.30, resetsIn: 86400)])
    #expect(usage.tightest?.kind == .weekly)
    #expect(usage.fiveHour?.remainingPercent == 93)
    #expect(usage.weekly?.remainingPercent == 70)
  }

  @Test func anExhaustedWeeklyOutlastsTheFiveHourReset() {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 1, resetsIn: 3600), window(.weekly, used: 1, resetsIn: 3 * 86400)])
    #expect(usage.blocking?.kind == .weekly)
    #expect(usage.blocking?.resetsAt == now.addingTimeInterval(3 * 86400))
  }

  @Test func aWindowWhoseResetPassedIsDropped() {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 1, resetsIn: -60), window(.weekly, used: 0.4, resetsIn: 86400)])
    let current = usage.current(now: now)
    #expect(current.fiveHour == nil)
    #expect(current.weekly != nil)
    #expect(current.blocking == nil)
    #expect(usage.hasPassedReset(now: now))
  }

  // MARK: Copy

  @Test func timeUntilResetReadsLikeAClock() {
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(4260), now: now) == "1 hr 11 min")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(4230), now: now) == "1 hr 11 min")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(7200), now: now) == "2 hr")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(25), now: now) == "1 min")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(-25), now: now) == "1 min")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(2 * 86400 + 3 * 3600), now: now) == "2 d 3 hr")
    #expect(AgentUsageFormat.duration(until: now.addingTimeInterval(86400), now: now) == "1 d")
  }

  @Test func resetTimeIsTheClockTodayAndTheWeekdayLater() {
    let locale = Locale(identifier: "en_GB")
    // now is Thu 03 Dec 2026 12:13 UTC.
    let today = utc.date(bySettingHour: 16, minute: 30, second: 0, of: now)!
    #expect(AgentUsageFormat.resetTime(today, now: now, calendar: utc, locale: locale) == "16:30")
    let monday = today.addingTimeInterval(4 * 86400)
    #expect(AgentUsageFormat.resetTime(monday, now: now, calendar: utc, locale: locale) == "Mon 16:30")
    let far = today.addingTimeInterval(9 * 86400)
    #expect(AgentUsageFormat.resetTime(far, now: now, calendar: utc, locale: locale) == "12 Dec at 16:30")
  }

  @Test func leftCopy() {
    #expect(AgentUsageFormat.left(window(.weekly, used: 0.3, resetsIn: nil)) == "70% left")
  }

  // MARK: Ring

  @Test func ringShowsWhatIsLeftOfTheTightestWindow() {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 0.41, resetsIn: 3600), window(.weekly, used: 0.2, resetsIn: 86400)])
    let ring = AgentUsageRingModel(state: .ready(usage), now: now)
    guard case .ring(let remaining) = ring.style else { Issue.record("expected a ring"); return }
    #expect(abs(remaining - 0.59) < 0.0001)
    #expect(ring.caption == "59% left")
    #expect(!ring.alert)
  }

  @Test func exhaustedRingCountsDownToTheReset() {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 1, resetsIn: 4260), window(.weekly, used: 0.5, resetsIn: 86400)])
    let ring = AgentUsageRingModel(state: .ready(usage), now: now)
    #expect(ring.style == .exhausted)
    #expect(ring.caption == "1 hr 11 min")
    #expect(ring.alert)
  }

  @Test func ringWithoutDataIsDottedWithAHint() {
    #expect(AgentUsageRingModel(state: .off, now: now) == AgentUsageRingModel(style: .empty, caption: "Set up", alert: false))
    #expect(AgentUsageRingModel(state: .signedOut, now: now).caption == "Sign in")
    #expect(AgentUsageRingModel(state: .loading, now: now).style == .empty)
    #expect(AgentUsageRingModel(state: .unavailable("x"), now: now).caption == "Unavailable")
    #expect(AgentUsageRingModel(state: .ready(AgentPlanUsage(windows: [])), now: now).caption == "No limits")
  }

  @Test func readingForTheCompactRingIsTheTightestUsedShare() throws {
    let usage = AgentPlanUsage(windows: [window(.fiveHour, used: 0.41, resetsIn: 3600), window(.weekly, used: 0.2, resetsIn: 86400)])
    let reading = try #require(usage.reading(now: now))
    #expect(abs(reading.fraction - 0.41) < 0.0001)
    #expect(reading.resetsAt == now.addingTimeInterval(3600))
    #expect(AgentPlanUsage(windows: []).reading(now: now) == nil)
  }

  // MARK: Detail rows

  @Test func detailListsFiveHourThenWeeklyAndTheTightestReset() {
    let usage = AgentPlanUsage(
      windows: [window(.weekly, used: 0.30, resetsIn: 3 * 86400), window(.fiveHour, used: 0.07, resetsIn: 3600)], resetCredits: 2)
    let detail = AgentUsageDetail(usage: usage, now: now)
    #expect(detail.rows.map(\.title) == ["5-hour limit", "Weekly"])
    #expect(detail.rows.map(\.caption) == ["93% left", "70% left"])
    #expect(detail.resetsAt == now.addingTimeInterval(3 * 86400))
    #expect(detail.canUseReset)
    #expect(!AgentUsageDetail(usage: AgentPlanUsage(windows: usage.windows, resetCredits: 0), now: now).canUseReset)
    #expect(!AgentUsageDetail(usage: AgentPlanUsage(windows: usage.windows), now: now).canUseReset)
  }
}
