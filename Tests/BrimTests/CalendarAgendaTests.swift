import Foundation
import SwiftUI
import Testing

@testable import Brim

struct CalendarAgendaTests {
  private var calendar: Calendar {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(identifier: "Europe/Bucharest")!
    value.firstWeekday = 2
    return value
  }

  private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
  }

  @Test func monthGridStartsOnFirstWeekdayAndHasSixWeeks() {
    let grid = CalendarAgendaBuilder.monthGrid(for: date(2026, 9, 15), calendar: calendar)
    #expect(grid.count == 42)
    // September 2026 starts on a Tuesday, so a Monday-first grid opens on August 31.
    #expect(calendar.isDate(grid[0], inSameDayAs: date(2026, 8, 31)))
    #expect(calendar.isDate(grid[1], inSameDayAs: date(2026, 9, 1)))
  }

  @Test func groupsByDayWithAllDayItemsFirst() {
    let items = [
      CalendarAgendaItem(
        id: "b", kind: .event, title: "Late", start: date(2026, 9, 24, 15), end: nil,
        isAllDay: false, color: .red, joinURL: nil),
      CalendarAgendaItem(
        id: "c", kind: .event, title: "Tomorrow", start: date(2026, 9, 25, 9), end: nil,
        isAllDay: false, color: .red, joinURL: nil),
      CalendarAgendaItem(
        id: "a", kind: .reminder, title: "All day", start: date(2026, 9, 24), end: nil,
        isAllDay: true, color: .orange, joinURL: nil),
    ]
    let days = CalendarAgendaBuilder.group(items, calendar: calendar)
    #expect(days.count == 2)
    #expect(days[0].items.map(\.id) == ["a", "b"])
    #expect(days[1].items.map(\.id) == ["c"])
  }

  @Test func quickAddParsesTitleAndTime() throws {
    let now = date(2026, 9, 24, 10)
    let draft = try #require(CalendarQuickAdd.parse("Lunch with Ana tomorrow at 1pm", now: now))
    #expect(draft.title == "Lunch with Ana")
    #expect(!draft.isAllDay)
    #expect(draft.end.timeIntervalSince(draft.start) == 3600)
  }

  @Test func quickAddWithoutTimeBecomesAllDay() throws {
    let draft = try #require(CalendarQuickAdd.parse("Mom's birthday on October 3", calendar: calendar))
    #expect(draft.isAllDay)
    #expect(draft.title.localizedCaseInsensitiveContains("birthday"))
    #expect(draft.end.timeIntervalSince(draft.start) == 86_400)
  }

  @Test func quickAddRejectsTextWithoutADate() {
    #expect(CalendarQuickAdd.parse("buy milk") == nil)
    #expect(CalendarQuickAdd.parse("   ") == nil)
  }

  private struct Block { let name: String; let start: Date; let end: Date; var link = false }

  private func pick(_ blocks: [Block], now: Date) -> String? {
    CalendarNextMeeting.pick(blocks, now: now, start: \.start, end: \.end, isMeeting: \.link)?.name
  }

  @Test func aLongRunningBlockDoesNotHideTheNextMeeting() {
    let now = date(2026, 9, 24, 10, 50)
    let focus = Block(name: "Focus time", start: date(2026, 9, 24, 9), end: date(2026, 9, 24, 17))
    let standup = Block(name: "Standup", start: date(2026, 9, 24, 11), end: date(2026, 9, 24, 11, 15))
    #expect(pick([focus, standup], now: now) == "Standup")
    // With nothing else today the long block is still shown.
    #expect(pick([focus], now: now) == "Focus time")
    // A short meeting already running stays ahead of the next one.
    let call = Block(name: "Call", start: date(2026, 9, 24, 10, 30), end: date(2026, 9, 24, 11, 30))
    #expect(pick([focus, call, standup], now: now) == "Call")
  }

  @Test func aLongMeetingInProgressKeepsItsCard() {
    let now = date(2026, 9, 24, 13, 30)
    let workshop = Block(name: "Workshop", start: date(2026, 9, 24, 13), end: date(2026, 9, 24, 17, 30), link: true)
    let sync = Block(name: "Sync", start: date(2026, 9, 24, 15), end: date(2026, 9, 24, 15, 30), link: true)
    let tomorrow = Block(name: "Standup", start: date(2026, 9, 25, 9), end: date(2026, 9, 25, 9, 15), link: true)
    // A meeting with a join link is never pushed aside, not even by another meeting it overlaps.
    #expect(pick([workshop, tomorrow], now: now) == "Workshop")
    #expect(pick([workshop, sync], now: now) == "Workshop")
    // A long block without a link only yields to something that starts before it ends.
    let focus = Block(name: "Focus time", start: date(2026, 9, 24, 9), end: date(2026, 9, 24, 17))
    #expect(pick([focus, tomorrow], now: now) == "Focus time")
    #expect(pick([focus, sync, tomorrow], now: now) == "Sync")
  }

  @Test func aMovedPinnedEventTakesItsNewTime() {
    let pin = PinnedCountdown(eventID: "e", title: "Old", start: date(2026, 9, 25, 9), end: date(2026, 9, 25, 10))
    func item(_ title: String, _ start: Date) -> CalendarAgendaItem {
      CalendarAgendaItem(id: "e", kind: .event, title: title, start: start, end: start.addingTimeInterval(1800),
                         isAllDay: false, color: .red, joinURL: nil)
    }
    // Two occurrences of a repeating event share the id; the one nearest the pin wins.
    let moved = pin.reconciled(with: [item("Weekly", date(2026, 9, 18, 9)), item("Renamed", date(2026, 9, 25, 11))])
    #expect(moved == PinnedCountdown(eventID: "e", title: "Renamed", start: date(2026, 9, 25, 11),
                                     end: date(2026, 9, 25, 11, 30)))
    #expect(pin.reconciled(with: []) == pin)
  }

  @Test func agendaKeepsTheEarliestEventsWhenItHasToCut() {
    let starts = (0..<5).reversed().map { date(2026, 9, 24, 9 + $0) }
    #expect(CalendarAgendaBuilder.earliest(starts, limit: 2, start: { $0 }) == [date(2026, 9, 24, 9), date(2026, 9, 24, 10)])
  }
}

