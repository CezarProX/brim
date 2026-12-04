// MessagesAttachmentLookup.swift
// Brim
//
// Finds the picture an incoming Messages notification carries, for the banner's "Photo" chip. The
// notification itself has no file, so this reads ~/Library/Messages/chat.db, which needs Full Disk
// Access. Brim never asks for that here: without it the database cannot be opened, the lookup finds
// nothing and the chip stays hidden.
//
// Matching: the notification names a contact, the database only handles. A chat is pinned when the
// title is its group name or the sender's handle, or the body is the text of one of its messages. A
// text body whose message is not written yet finds nothing (the retries look again). Without a pin
// (a picture-only banner) the recent window must hold a single chat. The picture is an image in that
// chat sent with the announced message (a photo and its caption are separate rows a moment apart).
// When it is unclear which chat the banner is about, nothing is shown rather than someone else's photo.

import Foundation
import SQLite3

enum MessagesAttachmentLookup {
  /// One incoming message, with its attachment when it has one.
  struct Row: Equatable, Sendable {
    let path: String?
    let mime: String?
    let date: Date
    let chatID: Int64
    let chatName: String?
    /// The message's text (an attachment-only message has none or the object character).
    let text: String?
    /// The sender's handle: a phone number or an email.
    let handle: String?

    init(path: String?, mime: String?, date: Date, chatID: Int64, chatName: String?, text: String? = nil,
         handle: String? = nil) {
      self.path = path
      self.mime = mime
      self.date = date
      self.chatID = chatID
      self.chatName = chatName
      self.text = text
      self.handle = handle
    }
  }

  /// How far before the notification its message may be (a slow banner), and after it (the two clocks).
  static let lookBack: TimeInterval = 90
  static let lookAhead: TimeInterval = 3
  /// Rows this close to the announced message belong to the same send (photo plus caption).
  static let sameSend: TimeInterval = 5

  static var databaseURL: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")
  }

  /// Full Disk Access check: the file must open for reading, not merely exist.
  static func isReadable(_ database: URL = databaseURL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: database) else { return false }
    try? handle.close()
    return true
  }

  /// The picture for `content`, when it is a Messages notification, the database can be read and the
  /// file is on disk. Call off the main thread.
  static func find(for content: NotificationContent, database: URL = databaseURL) -> URL? {
    guard content.bundleID == NotificationApps.messages, isReadable(database),
      let rows = try? query(database: database, around: content.date),
      let path = pick(rows, title: content.title, body: content.body, around: content.date)?.path
    else { return nil }
    let url = URL(fileURLWithPath: expand(path))
    return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
  }

  /// chat.db stores "~/Library/Messages/Attachments/…".
  static func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

  static func isImage(_ row: Row) -> Bool {
    guard let path = row.path else { return false }
    if let mime = row.mime?.lowercased(), !mime.isEmpty { return mime.hasPrefix("image/") }
    let ext = (path as NSString).pathExtension.lowercased()
    return ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "webp"].contains(ext)
  }

  /// How far before the notification the announced row may be when nothing pins the chat.
  static let unpinnedLookBack: TimeInterval = 15

  /// The picture row the banner announced, or nil when it cannot be told with confidence.
  /// A chat is pinned when the title is its group name or the sender's handle, or when the body is
  /// the text of one of its messages. A text body whose message is not in the database yet finds
  /// nothing (the retries look again); an unpinned picture banner needs the window to hold one chat.
  static func pick(_ rows: [Row], title: String, body: String = "", around date: Date) -> Row? {
    let near = rows.filter { $0.date >= date - lookBack && $0.date <= date + lookAhead }
    let hint = MessagesAttachmentHint.classify(body)
    let textRows = hint == .text ? near.filter { textMatches(body: body, text: $0.text) } : []
    if hint == .text, textRows.isEmpty { return nil }

    let pinned = Set(near.filter { row in
      (row.chatName != nil && row.chatName == title)
        || (row.handle.map { handleMatches(title: title, handle: $0) } ?? false)
        || textRows.contains(row)
    }.map(\.chatID))
    guard pinned.count <= 1 else { return nil }

    let pool: [Row]
    let announced: Row
    if let chat = pinned.first {
      pool = near.filter { $0.chatID == chat }
      let candidates = textRows.filter { $0.chatID == chat }
      guard let newest = (candidates.isEmpty ? pool : candidates).max(by: { $0.date < $1.date }) else { return nil }
      announced = newest
    } else {
      guard Set(near.map(\.chatID)).count == 1, let newest = near.max(by: { $0.date < $1.date }),
        newest.date >= date - unpinnedLookBack
      else { return nil }
      pool = near
      announced = newest
    }
    return pool.filter { isImage($0) && abs($0.date.timeIntervalSince(announced.date)) <= sameSend }
      .max { $0.date < $1.date }
  }

  /// The title is the row's handle: an email equal ignoring case, or a phone number whose digits are
  /// equal or share a suffix of at least 8 digits (a national number against its +country form).
  static func handleMatches(title: String, handle: String) -> Bool {
    let a = title.trimmingCharacters(in: .whitespaces), b = handle.trimmingCharacters(in: .whitespaces)
    if a.contains("@") || b.contains("@") { return a.lowercased() == b.lowercased() }
    let x = a.filter(\.isASCII).filter(\.isNumber), y = b.filter(\.isASCII).filter(\.isNumber)
    guard !x.isEmpty, !y.isEmpty else { return false }
    if x == y { return true }
    let shared = min(x.count, y.count)
    return shared >= 8 && x.suffix(shared) == y.suffix(shared)
  }

  /// Whitespace-collapsed, trimmed text for comparing a banner body with a message.
  static func normalized(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// The banner's body is this message's text; a body cut off with "…" matches as a prefix.
  static func textMatches(body: String, text: String?) -> Bool {
    let b = normalized(body), t = normalized(text ?? "")
    guard !b.isEmpty, !t.isEmpty else { return false }
    if b == t { return true }
    for mark in ["…", "..."] where b.hasSuffix(mark) {
      let prefix = String(b.dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
      if !prefix.isEmpty, t.hasPrefix(prefix) { return true }
    }
    return false
  }

  /// Incoming messages in the window with their attachments, newest first. Opens the live database
  /// read-only.
  static func query(database: URL, around date: Date) throws -> [Row] {
    var db: OpaquePointer?
    guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
      sqlite3_close(db)
      throw NSError(domain: "MessagesAttachments", code: 1)
    }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 500)
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      throw NSError(domain: "MessagesAttachments", code: 2)
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_int64(statement, 1, appleNanos(date - lookBack))
    sqlite3_bind_int64(statement, 2, appleNanos(date + lookAhead))
    var rows: [Row] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      rows.append(Row(
        path: sqlite3_column_text(statement, 0).map { String(cString: $0) },
        mime: sqlite3_column_text(statement, 1).map { String(cString: $0) },
        date: Self.date(fromApple: sqlite3_column_int64(statement, 2)),
        chatID: sqlite3_column_int64(statement, 3),
        chatName: sqlite3_column_text(statement, 4).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 },
        text: sqlite3_column_text(statement, 5).map { String(cString: $0) },
        handle: sqlite3_column_text(statement, 6).map { String(cString: $0) }))
    }
    return rows
  }

  static let sql = """
    SELECT a.filename, a.mime_type, m.date, j.chat_id, c.display_name, m.text, h.id
    FROM message m
    JOIN chat_message_join j ON j.message_id = m.ROWID
    LEFT JOIN chat c ON c.ROWID = j.chat_id
    LEFT JOIN handle h ON h.ROWID = m.handle_id
    LEFT JOIN message_attachment_join maj ON maj.message_id = m.ROWID
    LEFT JOIN attachment a ON a.ROWID = maj.attachment_id
    WHERE m.is_from_me = 0 AND m.date BETWEEN ? AND ?
    ORDER BY m.date DESC LIMIT 40
    """

  /// `message.date` is nanoseconds since 2001 on current macOS (seconds on very old databases).
  static func appleNanos(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000) }

  static func date(fromApple value: Int64) -> Date {
    let seconds = value > 10_000_000_000 ? Double(value) / 1_000_000_000 : Double(value)
    return Date(timeIntervalSinceReferenceDate: seconds)
  }
}
