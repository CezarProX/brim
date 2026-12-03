// MessagesOutbox.swift
// Brim
//
// Where attachments wait while Messages sends them. Messages' AppleScript `send` of a file has been
// reported to fail for files outside the user's Pictures folder on recent macOS, so voice messages
// are recorded into, and picked files copied into, ~/Pictures/Brim Messages. Files older than a day
// are removed the next time something is sent; Messages keeps its own copy once a send went out.

import Foundation

struct MessagesOutbox: Sendable {
  let folder: URL

  static let standard = MessagesOutbox(
    folder: FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Pictures", isDirectory: true)
      .appendingPathComponent("Brim Messages", isDirectory: true))

  /// How long a sent attachment stays in the outbox.
  static let keepFor: TimeInterval = 86_400

  enum Failure: Error { case notAFile }

  func contains(_ url: URL) -> Bool {
    url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
  }

  /// A fresh path in the outbox, for a recording.
  func newFile(named base: String, extension ext: String) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return unique(base, ext)
  }

  /// Copies `source` into the outbox under a name that does not overwrite anything.
  func stage(_ source: URL) throws -> URL {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
      throw Failure.notAFile
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let target = unique(source.deletingPathExtension().lastPathComponent, source.pathExtension)
    try FileManager.default.copyItem(at: source, to: target)
    return target
  }

  /// Removes files last changed more than `age` seconds ago.
  func purge(olderThan age: TimeInterval, now: Date = Date()) {
    let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { return }
    for file in files {
      guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
        let changed = values.contentModificationDate, now.timeIntervalSince(changed) > age
      else { continue }
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func unique(_ base: String, _ ext: String) -> URL {
    let name = base.isEmpty ? "Attachment" : base
    func url(_ suffix: String) -> URL {
      let file = folder.appendingPathComponent(name + suffix)
      return ext.isEmpty ? file : file.appendingPathExtension(ext)
    }
    var candidate = url("")
    var index = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      candidate = url(" \(index)")
      index += 1
    }
    return candidate
  }
}
