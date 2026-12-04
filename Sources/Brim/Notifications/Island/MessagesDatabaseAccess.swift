// MessagesDatabaseAccess.swift
// Brim
//
// Whether Brim may read Messages' database (Full Disk Access), found without prompting: a plain
// open(2) of chat.db. Reading a protected file fails with EPERM/EACCES and never shows a system
// dialog, unlike some other privacy checks.

import Foundation

enum MessagesDatabaseAccess: Equatable, Sendable {
  case readable, denied, missing

  /// The result of an open(2) on chat.db: `errno` is only looked at when the open failed.
  static func fromOpen(succeeded: Bool, errno code: Int32) -> MessagesDatabaseAccess {
    if succeeded { return .readable }
    switch code {
    case ENOENT: return .missing  // no Messages database on this Mac: never show a lock
    case EPERM, EACCES: return .denied
    default: return .denied
    }
  }

  /// Opens (and closes) the file read-only. Cheap enough to call on every Messages notification.
  static func probe(_ database: URL = MessagesAttachmentLookup.databaseURL) -> MessagesDatabaseAccess {
    let descriptor = open(database.path, O_RDONLY)
    if descriptor >= 0 {
      close(descriptor)
      return .readable
    }
    return fromOpen(succeeded: false, errno: errno)
  }
}
