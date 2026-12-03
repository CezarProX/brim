// MessagesReply.swift
// Brim
//
// Inline reply for Messages. The reply text and recipient are NEVER spliced into AppleScript
// source: the script is a fixed string with an `on run argv` handler, and the values are passed
// as separate process arguments to osascript. Needs Automation consent for Messages.

import Foundation

enum MessagesReply {
  /// Reads the arguments: recipient, payload and, for a file (voice message or picked file), the
  /// word "file", which turns the payload path into a file reference Messages sends as an attachment.
  static let preludeLines: [String] = [
    "on run argv",
    "set target to item 1 of argv",
    "set theText to item 2 of argv",
    "set payload to theText",
    "if (count of argv) > 2 then",
    "if item 3 of argv is \"file\" then set payload to POSIX file theText",
    "end if",
  ]

  /// Fixed source. Finds a one-to-one chat whose participant matches the notification title
  /// (full name, name or handle); falls back to a buddy lookup. Group chats match by chat name.
  static let scriptLines: [String] = preludeLines + [
    "tell application \"Messages\"",
    "repeat with c in chats",
    "set hit to false",
    "try",
    "if (count of participants of c) is 1 then",
    "set p to item 1 of participants of c",
    "if (full name of p is target) or (name of p is target) or (handle of p is target) then set hit to true",
    "else if name of c is target then",
    "set hit to true",
    "end if",
    "end try",
    "if hit then",
    "send payload to c",
    "return \"sent\"",
    "end if",
    "end repeat",
    "end tell",
    "error \"No conversation found for \" & target number 1",
    "end run",
  ]

  /// Full osascript argument vector. `--` stops option parsing so text starting with `-` is data.
  static func arguments(recipient: String, text: String, lines: [String] = scriptLines) -> [String] {
    lines.flatMap { ["-e", $0] } + ["--", recipient, text]
  }

  /// The same vector for an attachment: the path travels as data, followed by the "file" flag.
  static func arguments(recipient: String, file: URL, lines: [String] = scriptLines) -> [String] {
    lines.flatMap { ["-e", $0] } + ["--", recipient, file.path, "file"]
  }

  /// Sends a file (a voice message or a picked file) the same way as a text. Runs on a background
  /// queue; completion is delivered on the main queue.
  static func send(file: URL, to recipient: String, completion: @escaping (Result<Void, Failure>) -> Void) {
    guard !recipient.isEmpty, FileManager.default.isReadableFile(atPath: file.path) else {
      return completion(.failure(.empty))
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let result = run(arguments: arguments(recipient: recipient, file: file))
      DispatchQueue.main.async { completion(result) }
    }
  }

  enum Failure: Error, Equatable { case empty, scriptFailed(String), timedOut }

  /// A send that takes longer is stopped: an unresponsive Messages or a hidden Automation prompt
  /// would otherwise keep the reply bar busy until Brim is relaunched.
  static let timeout: TimeInterval = 20

  /// Runs on a background queue; completion is delivered on the main queue.
  static func send(_ text: String, to recipient: String, completion: @escaping (Result<Void, Failure>) -> Void) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !recipient.isEmpty else { return completion(.failure(.empty)) }
    DispatchQueue.global(qos: .userInitiated).async {
      let result = run(arguments: arguments(recipient: recipient, text: trimmed))
      DispatchQueue.main.async { completion(result) }
    }
  }

  static func run(arguments: [String]) -> Result<Void, Failure> {
    switch runCapturing(arguments: arguments) {
    case .success: return .success(())
    case .failure(let failure): return .failure(failure)
    }
  }

  /// Returns stdout. Exposed so tests can verify argument passing with a harmless script.
  static func runCapturing(arguments: [String], timeout: TimeInterval = timeout) -> Result<String, Failure> {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = arguments
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do { try process.run() } catch { return .failure(.scriptFailed(error.localizedDescription)) }
    let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    process.waitUntilExit()
    killer.cancel()
    if process.terminationReason == .uncaughtSignal { return .failure(.timedOut) }
    let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    guard process.terminationStatus == 0 else {
      let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      return .failure(.scriptFailed(message.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    return .success(stdout.trimmingCharacters(in: .newlines))
  }
}
