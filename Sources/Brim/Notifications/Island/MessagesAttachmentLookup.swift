// MessagesAttachmentLookup.swift
// Brim
//
// Finds the picture an incoming Messages notification carries, for the banner's "Photo" chip. The
// notification itself has no file, so this reads ~/Library/Messages/chat.db, which needs Full Disk
// Access. Brim never asks for that here: without it the database cannot be opened, the lookup finds
// nothing and the chip stays hidden.
//
// Matching: the notification names a contact, the database only handles, so the lookup goes by time.
// It takes incoming image attachments from just before the notification; if they all belong to one
// chat (or one is a group named like the notification) the newest is it, otherwise nothing is shown
// rather than someone else's photo.

import Foundation
import SQLite3

enum MessagesAttachmentLookup {
  struct Row: Equatable, Sendable {
    let path: String
    let mime: String?
    let date: Date
    let chatID: Int64
    let chatName: String?
  }

  /// How far before (a slow banner) and after (clock skew) the notification an attachment may be.
  static let lookBack: TimeInterval = 90
  static let lookAhead: TimeInterval = 15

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
      let row = pick(rows, title: content.title, around: content.date)
    else { return nil }
    let url = URL(fileURLWithPath: expand(row.path))
    return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
  }

  /// chat.db stores "~/Library/Messages/Attachments/…".
  static func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

  static func isImage(_ row: Row) -> Bool {
    if let mime = row.mime?.lowercased(), !mime.isEmpty { return mime.hasPrefix("image/") }
    let ext = (row.path as NSString).pathExtension.lowercased()
    return ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "webp"].contains(ext)
  }

  static func pick(_ rows: [Row], title: String, around date: Date) -> Row? {
    let near = rows.filter {
      isImage($0) && $0.date >= date - lookBack && $0.date <= date + lookAhead
    }
    let named = near.filter { $0.chatName != nil && $0.chatName == title }
    let pool = named.isEmpty ? near : named
    guard Set(pool.map(\.chatID)).count == 1 else { return nil }
    return pool.max { $0.date < $1.date }
  }

  /// Incoming attachments in the window, newest first. Opens the live database read-only.
  static func query(database: URL, around date: Date) throws -> [Row] {
    var db: OpaquePointer?
    guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
      sqlite3_close(db)
      throw NSError(domain: "MessagesAttachments", code: 1)
    }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 500)
    let sql = """
      SELECT a.filename, a.mime_type, m.date, j.chat_id, c.display_name
      FROM message m
      JOIN message_attachment_join maj ON maj.message_id = m.ROWID
      JOIN attachment a ON a.ROWID = maj.attachment_id
      JOIN chat_message_join j ON j.message_id = m.ROWID
      LEFT JOIN chat c ON c.ROWID = j.chat_id
      WHERE m.is_from_me = 0 AND a.filename IS NOT NULL AND m.date BETWEEN ? AND ?
      ORDER BY m.date DESC LIMIT 20
      """
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      throw NSError(domain: "MessagesAttachments", code: 2)
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_int64(statement, 1, appleNanos(date - lookBack))
    sqlite3_bind_int64(statement, 2, appleNanos(date + lookAhead))
    var rows: [Row] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      guard let path = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) else { continue }
      rows.append(Row(
        path: path,
        mime: sqlite3_column_text(statement, 1).map { String(cString: $0) },
        date: Self.date(fromApple: sqlite3_column_int64(statement, 2)),
        chatID: sqlite3_column_int64(statement, 3),
        chatName: sqlite3_column_text(statement, 4).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }))
    }
    return rows
  }

  /// `message.date` is nanoseconds since 2001 on current macOS (seconds on very old databases).
  static func appleNanos(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000) }

  static func date(fromApple value: Int64) -> Date {
    let seconds = value > 10_000_000_000 ? Double(value) / 1_000_000_000 : Double(value)
    return Date(timeIntervalSinceReferenceDate: seconds)
  }
}
