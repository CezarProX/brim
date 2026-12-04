import Foundation
import SQLite3
import Testing

@testable import Brim

private func message(_ body: String, from title: String = "Sam", date: Date = Date()) -> NotificationContent {
  NotificationContent(bundleID: NotificationApps.messages, appName: "Messages", title: title, body: body, date: date)
}

// MARK: - Unread count and in-place updates

@Suite struct MessagesBannerUnreadTests {
  @Test func badgeShowsFromTheSecondUnreadMessage() {
    #expect(NotificationUnread.badge(0) == nil)
    #expect(NotificationUnread.badge(1) == nil)
    #expect(NotificationUnread.badge(2) == 2)
    #expect(NotificationUnread.badge(140) == 140)
  }

  @Test func unreadCountsEveryMessageFromTheSameChatUntilRead() {
    var inbox = NotificationInbox()
    let first = message("Beach day was perfect!")
    inbox = inbox.recording(first)
    #expect(inbox.unread(for: first) == 1)
    let second = message("Come join us tomorrow!")
    inbox = inbox.recording(second)
    #expect(inbox.unread(for: second) == 2)
    #expect(inbox.unread(for: message("x", from: "Ana")) == 0)
    inbox = inbox.markingRead(InboxConversation.key(for: second))
    #expect(inbox.unread(for: second) == 0)
  }

  @Test func aNewMessageFromTheShownChatReplacesTheCardInPlace() {
    let first = message("Beach day was perfect!")
    let queue = NotificationQueue().merging(first).merging(message("Come join us tomorrow!"))
    #expect(queue.overflow == 0)
    #expect(queue.current?.body == "Come join us tomorrow!")
    // Same card identity, so a draft or a recording in progress stays attached to it.
    #expect(queue.current?.id == first.id)
  }

  @Test func otherChatsAndAppsStillQueue() {
    let queue = NotificationQueue().merging(message("hi")).merging(message("yo", from: "Ana"))
    #expect(queue.overflow == 1)
    let slack = NotificationContent(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", title: "t", body: "1")
    let slacks = NotificationQueue().merging(slack).merging(
      NotificationContent(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", title: "t", body: "2"))
    #expect(slacks.overflow == 1)
  }
}

// MARK: - What the banner says after a reply

@Suite struct MessagesSentPreviewTests {
  @Test func textReplyReadsYouColonText() {
    #expect(SentReply.text("Save me a spot!").line == "Save me a spot!")
    #expect(SentReply.text("x").prefix == "You")
    let memo = VoiceNote(url: URL(fileURLWithPath: "/tmp/a.m4a"), duration: 2.4, levels: [0.2, 0.5])
    #expect(SentReply.audio(memo).line == "Audio message")
    #expect(SentReply.file(name: "Plan.pdf").line == "Plan.pdf")
  }

  @Test func cardHeightFollowsWhatIsShown() {
    typealias M = NotificationCardMetrics
    let plain = M.Layout()
    #expect(M.height(plain) == M.plain)
    #expect(M.height(M.Layout(replyBar: true)) == M.withReply)
    #expect(M.height(M.Layout(replyBar: true, linking: true)) == M.linking)
    let chip = M.height(M.Layout(replyBar: true, attachmentChip: true))
    #expect(chip == M.withReply + M.chipRow)
    let photo = M.height(M.Layout(replyBar: true, attachmentChip: true, photoOpen: true))
    #expect(photo == chip + M.photoCard)
    // A sent text closes the reply bar; a sent voice message shows its player row in its place.
    #expect(M.height(M.Layout(sent: .text("ok"))) == M.plain)
    let memo = VoiceNote(url: URL(fileURLWithPath: "/tmp/a.m4a"), duration: 2, levels: [])
    #expect(M.height(M.Layout(sent: .audio(memo))) == M.withReply)
  }
}

// MARK: - Voice message recording

@Suite struct VoiceNoteMachineTests {
  private let t0 = Date(timeIntervalSince1970: 50)
  private let file = URL(fileURLWithPath: "/tmp/voice.m4a")

  @Test func recordStopSendSent() {
    var state = VoiceNoteState.idle
    state = state.reduced(.start(t0))
    #expect(state == .recording(since: t0))
    let memo = VoiceNote(url: file, duration: 2.1, levels: [0.1, 0.9])
    state = state.reduced(.stopped(memo))
    #expect(state == .recorded(memo))
    state = state.reduced(.send)
    #expect(state == .sending(memo))
    #expect(state.isBusy)
    state = state.reduced(.sendFinished(success: true))
    #expect(state == .sent(memo))
  }

  @Test func cancelFromAnyLiveStateDiscards() {
    let memo = VoiceNote(url: file, duration: 2, levels: [])
    #expect(VoiceNoteState.recording(since: t0).reduced(.cancel) == .idle)
    #expect(VoiceNoteState.recorded(memo).reduced(.cancel) == .idle)
    // A send in flight cannot be cancelled half way.
    #expect(VoiceNoteState.sending(memo).reduced(.cancel) == .sending(memo))
  }

  @Test func tooShortARecordingIsDropped() {
    let blip = VoiceNote(url: file, duration: VoiceNote.minimumDuration / 2, levels: [])
    #expect(VoiceNoteState.recording(since: t0).reduced(.stopped(blip)) == .failed(.tooShort))
  }

  @Test func aFailedSendKeepsTheRecordingToRetry() {
    let memo = VoiceNote(url: file, duration: 2, levels: [])
    #expect(VoiceNoteState.sending(memo).reduced(.sendFinished(success: false)) == .recorded(memo))
  }

  @Test func invalidEventsChangeNothing() {
    #expect(VoiceNoteState.idle.reduced(.send) == .idle)
    #expect(VoiceNoteState.idle.reduced(.sendFinished(success: true)) == .idle)
    #expect(VoiceNoteState.recording(since: t0).reduced(.start(t0 + 1)) == .recording(since: t0))
    #expect(VoiceNoteState.idle.reduced(.permissionDenied) == .failed(.microphoneDenied))
    #expect(VoiceNoteState.failed(.tooShort).reduced(.start(t0)) == .recording(since: t0))
  }

  @Test func levelsAndClock() {
    #expect(VoiceLevels.normalized(power: -160) == 0)
    #expect(VoiceLevels.normalized(power: 0) == 1)
    #expect(VoiceLevels.normalized(power: 3) == 1)
    let mid = VoiceLevels.normalized(power: -25)
    #expect(mid > 0.3 && mid < 0.7)
    #expect(VoiceLevels.bars([0.1, 0.2, 0.9, 0.4], count: 2) == [0.2, 0.9])
    #expect(VoiceLevels.bars([0.5], count: 3) == [0, 0, 0.5])
    #expect(VoiceLevels.bars([], count: 2) == [0, 0])
    #expect(VoiceNote.clock(0) == "0:00")
    #expect(VoiceNote.clock(2.7) == "0:02")
    #expect(VoiceNote.clock(75) == "1:15")
  }
}

// MARK: - Sending a file through Messages

@Suite struct MessagesFileSendTests {
  @Test func fileTravelsAsAnArgumentWithTheFileFlag() {
    let path = "/Users/me/Pictures/Brim Messages/a \"b\".m4a"
    let args = MessagesReply.arguments(recipient: "Sam", file: URL(fileURLWithPath: path))
    #expect(args.suffix(4) == ["--", "Sam", path, "file"])
    let sources = stride(from: 1, to: args.count - 4, by: 2).map { args[$0] }
    #expect(!sources.contains { $0.contains(path) })
  }

  @Test func scriptTurnsTheFileFlagIntoAFileReference() {
    // The real prelude, with a harmless ending in place of the Messages block.
    let probe = MessagesReply.preludeLines + ["return (class of payload as text) & \"|\" & (payload as text)", "end run"]
    let file = MessagesReply.runCapturing(
      arguments: MessagesReply.arguments(recipient: "Sam", file: URL(fileURLWithPath: "/tmp/x y.m4a"), lines: probe))
    guard case .success(let out) = file else { Issue.record("osascript failed: \(file)"); return }
    #expect(out.hasPrefix("«class furl»|"))
    #expect(out.hasSuffix("tmp:x y.m4a"))
    let text = MessagesReply.runCapturing(arguments: MessagesReply.arguments(recipient: "Sam", text: "hello", lines: probe))
    #expect(text == .success("text|hello"))
  }

  @Test func outboxStagesACopyAndPurgesOldFiles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let outbox = MessagesOutbox(folder: root)
    let source = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).txt")
    try Data("hi".utf8).write(to: source)
    defer { try? FileManager.default.removeItem(at: source) }
    let staged = try outbox.stage(source)
    #expect(staged.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
    #expect(try Data(contentsOf: staged) == Data("hi".utf8))
    #expect(FileManager.default.fileExists(atPath: source.path))
    // Two files with the same name do not overwrite each other.
    #expect(try outbox.stage(source) != staged)

    let old = root.appendingPathComponent("old.m4a")
    try Data("x".utf8).write(to: old)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3 * 86_400)], ofItemAtPath: old.path)
    outbox.purge(olderThan: 86_400)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(FileManager.default.fileExists(atPath: staged.path))
  }

  @Test func outboxRefusesAFolder() throws {
    let outbox = MessagesOutbox(folder: FileManager.default.temporaryDirectory.appendingPathComponent("o-\(UUID().uuidString)"))
    #expect(throws: (any Error).self) { try outbox.stage(FileManager.default.temporaryDirectory) }
  }
}

// MARK: - Incoming photo lookup (chat.db fixture)

@Suite struct MessagesAttachmentLookupTests {
  /// Apple's reference date in nanoseconds, as chat.db stores `message.date`.
  private static func appleNanos(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000) }

  /// A chat.db with the tables and columns the lookup reads.
  /// A row with `path == nil` is a text-only message.
  private static func fixture(_ rows: [(chat: Int64, chatName: String?, fromMe: Bool, date: Date, path: String?, mime: String)]) throws -> URL {
    try fixture(detailed: rows.map {
      FixtureRow(chat: $0.chat, chatName: $0.chatName, fromMe: $0.fromMe, date: $0.date, path: $0.path, mime: $0.mime)
    })
  }

  struct FixtureRow {
    var chat: Int64
    var chatName: String? = nil
    var fromMe = false
    var date: Date
    var path: String? = nil
    var mime = ""
    var text = "text"
    var handle: String? = nil
  }

  private static func fixture(detailed rows: [FixtureRow]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString).db")
    var db: OpaquePointer?
    try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    let schema = """
      CREATE TABLE message (ROWID INTEGER PRIMARY KEY, text TEXT, is_from_me INTEGER, date INTEGER, handle_id INTEGER);
      CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);
      CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY, filename TEXT, mime_type TEXT, transfer_name TEXT);
      CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);
      CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, display_name TEXT);
      CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER, message_date INTEGER);
      """
    try #require(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
    for (index, row) in rows.enumerated() {
      let id = index + 1
      let name = row.chatName.map { "'\($0)'" } ?? "NULL"
      let attachment = row.path.map { path in
        """
        INSERT INTO attachment VALUES (\(id), '\(path)', '\(row.mime)', 'IMG.heic');
        INSERT INTO message_attachment_join VALUES (\(id), \(id));
        """
      } ?? ""
      let handle = row.handle.map { "INSERT INTO handle VALUES (\(id), '\($0)');" } ?? ""
      let sql = """
        INSERT OR IGNORE INTO chat VALUES (\(row.chat), \(name));
        \(handle)
        INSERT INTO message VALUES (\(id), '\(row.text)', \(row.fromMe ? 1 : 0), \(appleNanos(row.date)), \(row.handle == nil ? 0 : id));
        \(attachment)
        INSERT INTO chat_message_join VALUES (\(row.chat), \(id), \(appleNanos(row.date)));
        """
      try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    return url
  }

  private let now = Date(timeIntervalSinceReferenceDate: 790_000_000)

  @Test func findsTheIncomingPhotoNearTheNotification() throws {
    let db = try Self.fixture([
      (1, nil, false, now - 3, "~/Library/Messages/Attachments/ab/beach.heic", "image/heic"),
      (2, nil, false, now - 3600, "~/Library/Messages/Attachments/cd/old.jpg", "image/jpeg"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(rows.count == 1)
    let picked = try #require(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now)?.path)
    #expect(picked.hasSuffix("beach.heic"))
    #expect(MessagesAttachmentLookup.expand(picked).hasPrefix(NSHomeDirectory()))
  }

  @Test func aTextOnlyMessageDoesNotBorrowAnotherChatsRecentPhoto() throws {
    // Ana sent a photo a minute ago; the banner is Sam's text.
    let db = try Self.fixture([
      (2, nil, false, now - 60, "~/a/ana.jpg", "image/jpeg"),
      (1, nil, false, now - 1, nil, ""),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(rows.count == 2)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now) == nil)
  }

  @Test func aLaterTextInTheSameChatDoesNotReshowItsEarlierPhoto() throws {
    let db = try Self.fixture([
      (1, nil, false, now - 40, "~/a/beach.jpg", "image/jpeg"),
      (1, nil, false, now - 1, nil, ""),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now) == nil)
  }

  @Test func aPhotoWithItsCaptionIsFound() throws {
    // Messages stores the caption and the picture as two rows a moment apart.
    let db = try Self.fixture([
      (1, nil, false, now - 2, "~/a/beach.jpg", "image/jpeg"),
      (1, nil, false, now - 1, nil, ""),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now)?.path == "~/a/beach.jpg")
  }

  @Test func ignoresSentPhotosAndNonImages() throws {
    let db = try Self.fixture([
      (1, nil, true, now - 2, "~/a/mine.jpg", "image/jpeg"),
      (1, nil, false, now - 2, "~/a/voice.caf", "audio/x-caf"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now) == nil)
  }

  @Test func twoChatsSendingPhotosAtOnceIsAmbiguousSoNothingShows() throws {
    let db = try Self.fixture([
      (1, nil, false, now - 2, "~/a/one.jpg", "image/jpeg"),
      (2, nil, false, now - 4, "~/a/two.jpg", "image/jpeg"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(rows.count == 2)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now) == nil)
  }

  @Test func aGroupNamedLikeTheNotificationWinsTheTie() throws {
    let db = try Self.fixture([
      (1, "Beach crew", false, now - 2, "~/a/group.jpg", "image/jpeg"),
      (2, nil, false, now - 4, "~/a/other.jpg", "image/jpeg"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Beach crew", around: now)?.path == "~/a/group.jpg")
  }

  @Test func newestPhotoOfTheOneChatIsPicked() throws {
    let db = try Self.fixture([
      (1, nil, false, now - 20, "~/a/first.jpg", "image/jpeg"),
      (1, nil, false, now - 1, "~/a/second.jpg", "image/jpeg"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", around: now)?.path == "~/a/second.jpg")
  }

  @Test func anUnreadableDatabaseFindsNothing() {
    let missing = URL(fileURLWithPath: "/nonexistent/chat.db")
    #expect(MessagesAttachmentLookup.find(for: message("x"), database: missing) == nil)
    // Only Messages notifications are looked up.
    let slack = NotificationContent(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", title: "Sam", body: "x")
    #expect(MessagesAttachmentLookup.find(for: slack, database: missing) == nil)
  }

  @Test func findReturnsOnlyAFileThatExists() throws {
    let image = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString).jpg")
    try Data([0xFF, 0xD8, 0xFF]).write(to: image)
    defer { try? FileManager.default.removeItem(at: image) }
    let db = try Self.fixture([(1, nil, false, now - 2, image.path, "image/jpeg")])
    defer { try? FileManager.default.removeItem(at: db) }
    let found = MessagesAttachmentLookup.find(for: message("Attachment: 1 Image", date: now), database: db)
    #expect(found?.standardizedFileURL == image.standardizedFileURL)
    try FileManager.default.removeItem(at: image)
    #expect(MessagesAttachmentLookup.find(for: message("Attachment: 1 Image", date: now), database: db) == nil)
  }

  // MARK: Wrong-photo tightening

  /// Only chat B (someone else) has a photo, a minute ago; Ana's text banner has no row yet.
  @Test func aTextBannerWhoseRowIsNotWrittenYetFindsNothing() throws {
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 2, date: now - 60, path: "~/a/b.jpg", mime: "image/jpeg", text: "", handle: "+40711111111")
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(rows.count == 1)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Ana", body: "Are you coming tonight?", around: now) == nil)
  }

  @Test func theCaptionPinsThePhoto() throws {
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 2, path: "~/a/beach.jpg", mime: "image/jpeg", text: "", handle: "+40711111111"),
      FixtureRow(chat: 1, date: now - 1, text: "Look at this", handle: "+40711111111"),
      FixtureRow(chat: 2, date: now - 3, path: "~/a/other.jpg", mime: "image/jpeg", text: "", handle: "+40722222222"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Ana", body: "Look  at this", around: now)?.path == "~/a/beach.jpg")
  }

  @Test func aTruncatedCaptionStillPins() throws {
    let long = "Look at this view from the top of the mountain we climbed"
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 2, path: "~/a/view.jpg", mime: "image/jpeg", text: "", handle: "a@b.co"),
      FixtureRow(chat: 1, date: now - 1, text: long, handle: "a@b.co"),
      FixtureRow(chat: 2, date: now - 3, path: "~/a/other.jpg", mime: "image/jpeg", text: ""),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "X", body: "Look at this view from the top…", around: now)?.path == "~/a/view.jpg")
  }

  @Test func theHandleTitlePinsTheChat() throws {
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 2, path: "~/a/mine.jpg", mime: "image/jpeg", text: "", handle: "+40 711 111 111"),
      FixtureRow(chat: 2, date: now - 3, path: "~/a/other.jpg", mime: "image/jpeg", text: "", handle: "+40722222222"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "0711 111 111", body: "Attachment: 1 Image", around: now)?.path == "~/a/mine.jpg")
    #expect(MessagesAttachmentLookup.pick(rows, title: "+40722222222", body: "", around: now)?.path == "~/a/other.jpg")
  }

  @Test func anEmailTitleMatchesCaseInsensitively() throws {
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 2, path: "~/a/mine.jpg", mime: "image/jpeg", text: "", handle: "Sam@Example.com"),
      FixtureRow(chat: 2, date: now - 3, path: "~/a/other.jpg", mime: "image/jpeg", text: "", handle: "x@y.com"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "sam@example.com", body: "Photo", around: now)?.path == "~/a/mine.jpg")
  }

  @Test func theSameTextInTwoChatsIsAmbiguous() throws {
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 2, path: "~/a/one.jpg", mime: "image/jpeg", text: "", handle: "a@a.com"),
      FixtureRow(chat: 1, date: now - 1, text: "ok", handle: "a@a.com"),
      FixtureRow(chat: 2, date: now - 3, path: "~/a/two.jpg", mime: "image/jpeg", text: "", handle: "b@b.com"),
      FixtureRow(chat: 2, date: now - 2.5, text: "ok", handle: "b@b.com"),
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", body: "ok", around: now) == nil)
  }

  @Test func anOldAnnouncedRowIsNotATextlessBannersMessage() throws {
    // A placeholder banner whose newest row is 40 s old: too far back to be the one announced.
    let db = try Self.fixture(detailed: [
      FixtureRow(chat: 1, date: now - 40, path: "~/a/old.jpg", mime: "image/jpeg", text: "")
    ])
    defer { try? FileManager.default.removeItem(at: db) }
    let rows = try MessagesAttachmentLookup.query(database: db, around: now)
    #expect(MessagesAttachmentLookup.pick(rows, title: "Sam", body: "Photo", around: now) == nil)
  }

  @Test func handleMatchingRules() {
    typealias L = MessagesAttachmentLookup
    #expect(L.handleMatches(title: "Sam@x.com", handle: "sam@X.com"))
    #expect(L.handleMatches(title: "+40 711-111-111", handle: "+40711111111"))
    #expect(L.handleMatches(title: "0711 111 111", handle: "+40711111111"))
    #expect(!L.handleMatches(title: "0711 111 112", handle: "+40711111111"))
    #expect(!L.handleMatches(title: "12345", handle: "+40712345"))  // under 8 digits and not equal
    #expect(!L.handleMatches(title: "Ana", handle: "+40711111111"))
  }
}
