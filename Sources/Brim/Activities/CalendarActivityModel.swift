import AppKit
import EventKit

enum MeetingLink {
  static func validated(_ text: String) -> URL? {
    guard text.count <= 4096, let url = URL(string: text), url.scheme == "https",
      url.user == nil, url.password == nil, let host = url.host?.lowercased(),
      ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"]
        .contains(where: { host == $0 || host.hasSuffix("." + $0) })
    else { return nil }
    return url
  }

  static func find(in text: String) -> URL? {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    else { return nil }
    let bounded = String(text.prefix(20_000))
    return detector.matches(in: bounded, range: NSRange(bounded.startIndex..., in: bounded))
      .compactMap { $0.url.flatMap { validated($0.absoluteString) } }.first
  }
}

/// Which event the island treats as "the next meeting".
enum CalendarNextMeeting {
  /// A block that has run this long already ("Focus time", "Working hours") steps aside for real meetings.
  static let longBlock: TimeInterval = 4 * 3600

  /// The earliest event that has not ended. A meeting in progress (it has a join link) always keeps its card;
  /// only a long block without one steps aside, and only for an event that starts before the block ends.
  static func pick<Event>(
    _ events: [Event], now: Date, start: (Event) -> Date, end: (Event) -> Date, isMeeting: (Event) -> Bool
  ) -> Event? {
    let open = events.filter { end($0) > now }.sorted { start($0) < start($1) }
    func yields(_ block: Event) -> Bool {
      start(block) <= now && end(block).timeIntervalSince(start(block)) >= longBlock && !isMeeting(block)
        && open.contains { start($0) > now && start($0) < end(block) }
    }
    return open.first { !yields($0) } ?? open.first
  }
}

struct CalendarMeeting: Identifiable, Equatable {
  let id: String
  let title: String
  let startsAt: Date
  let endsAt: Date
  let calendar: String
  let joinURL: URL?
}

@MainActor
final class CalendarActivityModel: ObservableObject {
  static let shared = CalendarActivityModel()
  @Published private(set) var meeting: CalendarMeeting?
  func setMeeting(_ value: CalendarMeeting?) { if meeting != value { meeting = value } }
  @Published var status = "Connect Calendar to see your next meeting."
  @Published private(set) var isWorking = false
  /// The next two weeks of events and due reminders, grouped by day.
  @Published var agenda: [CalendarAgendaDay] = []
  /// An event the user chose with "Count down to this"; it overrides the automatic next meeting.
  @Published var pinned: PinnedCountdown? = PinnedCountdownStore.load()
  var agendaEvents: [CalendarAgendaItem] = []
  var agendaReminders: [CalendarAgendaItem] = []
  let eventStore = EKEventStore()
  private var store: EKEventStore { eventStore }
  private var timer: Timer?
  private var observer: NSObjectProtocol?
  /// A sync posts store changes in bursts; they are folded into one refresh.
  private var pendingStoreRefresh: Task<Void, Never>?
  /// Join links found in event text, by event id and modification date, so a refresh doesn't rescan every note.
  private var joinLinks: [String: (modified: Date?, url: URL?)] = [:]
  var enabled: Bool { AppSettings.shared.calendarActivityEnabled }

  func start() {
    guard timer == nil, enabled else { return }
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refresh() }
    }
    observer = NotificationCenter.default.addObserver(
      forName: .EKEventStoreChanged, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.storeChanged() }
    }
  }

  private func storeChanged() {
    pendingStoreRefresh?.cancel()
    pendingStoreRefresh = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      self?.refresh()
    }
  }

  /// The meeting link in an event's URL, location or notes.
  func joinURL(for event: EKEvent) -> URL? {
    let key = event.eventIdentifier ?? event.calendarItemIdentifier
    if let cached = joinLinks[key], cached.modified == event.lastModifiedDate { return cached.url }
    let url = MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n"))
    if joinLinks.count > 1000 { joinLinks = [:] }
    joinLinks[key] = (event.lastModifiedDate, url)
    return url
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    pendingStoreRefresh?.cancel()
    pendingStoreRefresh = nil
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
  }

  func connect() async {
    guard !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      guard try await store.requestFullAccessToEvents() else {
        status =
          "Calendar access is off. Enable Brim in System Settings → Privacy & Security → Calendars."
        return
      }
      AppSettings.shared.calendarActivityEnabled = true
      store.reset()
      start()
      refresh()
    } catch { status = L10n.tr("Couldn’t connect Calendar: %@", error.localizedDescription) }
  }

  func disconnect() {
    stop()
    AppSettings.shared.calendarActivityEnabled = false
    meeting = nil
    agenda = []
    status = "Calendar is disconnected."
  }

  func refresh(now: Date = .now) {
    guard enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
      meeting = nil
      if enabled { status = "Calendar access is required." }
      return
    }
    let predicate = store.predicateForEvents(
      withStart: now.addingTimeInterval(-3600),
      end: now.addingTimeInterval(86_400), calendars: nil)
    // The agenda first: the pinned countdown is checked against it below.
    refreshAgenda(now: now)
    let candidates = store.events(matching: predicate).filter {
      !$0.isAllDay && $0.endDate > now && $0.status != .canceled
        && !($0.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined }
          ?? false)
    }
    let next = CalendarNextMeeting.pick(
      candidates, now: now, start: \.startDate, end: \.endDate, isMeeting: { self.joinURL(for: $0) != nil })
    let found = next.map {
      CalendarMeeting(
        id: $0.eventIdentifier ?? $0.calendarItemIdentifier,
        title: String(($0.title ?? "Meeting").prefix(200)),
        startsAt: $0.startDate, endsAt: $0.endDate, calendar: $0.calendar.title,
        joinURL: joinURL(for: $0))
    }
    // Assigned only on a change, so the 30 s pass doesn't redraw everything that watches the meeting.
    setMeeting(pinnedMeeting(now: now) ?? found)
    let message = meeting == nil ? "No upcoming events in the next 24 hours." : "Calendar connected"
    if status != message { status = message }
  }

  /// The island shows a meeting from 10 minutes before it starts until it ends.
  static let leadTime: TimeInterval = 600

  var isLive: Bool {
    guard let meeting else { return false }
    if let pinned, pinned.eventID == meeting.id { return CountdownPolicy.isVisible(pinned, now: .now) }
    return CountdownPolicy.isMeetingLive(start: meeting.startsAt, end: meeting.endsAt, now: .now, lead: Self.leadTime)
  }

  func join(_ expectedID: String) {
    refresh()
    guard let meeting, meeting.id == expectedID, let url = meeting.joinURL else { return }
    NSWorkspace.shared.open(url)
  }
}
