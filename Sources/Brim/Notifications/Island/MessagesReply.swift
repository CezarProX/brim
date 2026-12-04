// MessagesReply.swift
// Brim
//
// Inline reply for Messages. The reply text and recipient are NEVER spliced into AppleScript
// source: the script is a fixed string with an `on run argv` handler, and the values are passed
// as separate process arguments to osascript. Needs Automation consent for Messages.

import Foundation

enum MessagesReply {
  /// Reads the arguments: recipient, payload, then optionally the kind ("file" turns the payload path
  /// into a file reference Messages sends as an attachment, "text" keeps it text) and "handle" when the
  /// recipient is a phone number or an email address (only then may the buddy fallback start a chat).
  static let preludeLines: [String] = [
    "on run argv",
    "set target to item 1 of argv",
    "set theText to item 2 of argv",
    "set payload to theText",
    "set isFile to false",
    "set byHandle to false",
    "if (count of argv) > 2 then",
    "if item 3 of argv is \"file\" then",
    "set payload to POSIX file theText",
    "set isFile to true",
    "end if",
    "end if",
    "if (count of argv) > 3 then set byHandle to (item 4 of argv is \"handle\")",
  ]

  /// Fixed source.
  /// 1. A chat whose only participant matches the target (full name, name or handle), or a group chat
  ///    named like it, gets the payload.
  /// 2. When the target is a handle and no chat matched, the payload (text or file alike) goes to that
  ///    handle's participant on an enabled account: iMessage first, the other accounts after.
  /// A file send then watches Messages' outgoing transfer of that file: one Messages marks failed raises
  /// error 2; one it never lists within 2 s, or that is still uploading after 8 s, counts as sent.
  /// Automation denied (-1743) and a failed transfer (2) always propagate.
  static let scriptLines: [String] = preludeLines + [
    "set fileName to \"\"",
    "if isFile then",
    "set AppleScript's text item delimiters to \"/\"",
    "set fileName to last text item of theText",
    "set AppleScript's text item delimiters to \"\"",
    "end if",
    "set known to my transferIDs(fileName, isFile)",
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
    "if isFile then my confirmFile(fileName, known)",
    "return \"sent\"",
    "end if",
    "end repeat",
    "end tell",
    "if not byHandle then error \"No conversation found for \" & target number 1",
    "set lastError to \"\"",
    "tell application \"Messages\"",
    "repeat with pass from 1 to 2",
    "repeat with a in accounts",
    "try",
    "set isIMessage to (service type of a is iMessage)",
    "if (enabled of a) and ((pass is 1 and isIMessage) or (pass is 2 and not isIMessage)) then",
    "set b to participant target of a",
    "send payload to b",
    "if isFile then my confirmFile(fileName, known)",
    "return \"sent\"",
    "end if",
    "on error msg number n",
    "if n is -1743 or n is 2 then error msg number n",
    "set lastError to msg",
    "end try",
    "end repeat",
    "end repeat",
    "end tell",
    "error \"No conversation found for \" & target & \" (\" & lastError & \")\" number 1",
    "end run",
    "on transferIDs(fileName, isFile)",
    "if not isFile then return {}",
    "try",
    "tell application \"Messages\" to return id of (file transfers whose name is fileName)",
    "on error",
    "return {}",
    "end try",
    "end transferIDs",
    "on confirmFile(fileName, known)",
    "tell application \"Messages\"",
    "set seen to false",
    "repeat with attempt from 1 to 16",
    "delay 0.5",
    "set xferState to missing value",
    "try",
    "repeat with t in (file transfers whose name is fileName and direction is outgoing)",
    "if known does not contain (id of t) then set xferState to transfer status of t",
    "end repeat",
    "end try",
    "if xferState is failed then error \"Messages couldn't send the file\" number 2",
    "if xferState is finished then return",
    "if xferState is not missing value then set seen to true",
    "if (not seen) and attempt > 3 then return",
    "end repeat",
    "end tell",
    "end confirmFile",
  ]

  /// A phone number or an email address, which Messages can start a new conversation with. A contact
  /// name never is: the buddy fallback must not open a chat with a made-up handle.
  static func isHandle(_ recipient: String) -> Bool {
    let trimmed = recipient.trimmingCharacters(in: .whitespaces)
    if trimmed.contains("@") {
      let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
      return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !trimmed.contains(" ")
    }
    let allowed = CharacterSet(charactersIn: "+0123456789 ()-.")
    let digits = trimmed.filter(\.isNumber).count
    return digits >= 3 && trimmed.unicodeScalars.allSatisfy(allowed.contains)
  }

  /// "file" (always for an attachment) and "handle" (only for a handle) after the payload.
  private static func flags(_ recipient: String, file: Bool) -> [String] {
    if isHandle(recipient) { return [file ? "file" : "text", "handle"] }
    return file ? ["file"] : []
  }

  /// Full osascript argument vector. `--` stops option parsing so text starting with `-` is data.
  static func arguments(recipient: String, text: String, lines: [String] = scriptLines) -> [String] {
    lines.flatMap { ["-e", $0] } + ["--", recipient, text] + flags(recipient, file: false)
  }

  /// The same vector for an attachment: the path travels as data, followed by the "file" flag.
  static func arguments(recipient: String, file: URL, lines: [String] = scriptLines) -> [String] {
    lines.flatMap { ["-e", $0] } + ["--", recipient, file.path] + flags(recipient, file: true)
  }

  /// Sends a file (a voice message or a picked file) the same way as a text. Runs on a background
  /// queue; completion is delivered on the main queue.
  static func send(file: URL, to recipient: String, completion: @escaping (Result<Void, Failure>) -> Void) {
    guard !recipient.isEmpty, FileManager.default.isReadableFile(atPath: file.path) else {
      return completion(.failure(.empty))
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let result = run(arguments: arguments(recipient: recipient, file: file), timeout: fileTimeout)
      DispatchQueue.main.async { completion(result) }
    }
  }

  enum Failure: Error, Equatable { case empty, scriptFailed(String), timedOut }

  /// A send that takes longer is stopped: an unresponsive Messages or a hidden Automation prompt
  /// would otherwise keep the reply bar busy until Brim is relaunched.
  static let timeout: TimeInterval = 20
  /// A file send also waits up to 8 s for Messages to report its transfer.
  static let fileTimeout: TimeInterval = 40

  /// Runs on a background queue; completion is delivered on the main queue.
  static func send(_ text: String, to recipient: String, completion: @escaping (Result<Void, Failure>) -> Void) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !recipient.isEmpty else { return completion(.failure(.empty)) }
    DispatchQueue.global(qos: .userInitiated).async {
      let result = run(arguments: arguments(recipient: recipient, text: trimmed))
      DispatchQueue.main.async { completion(result) }
    }
  }

  static func run(arguments: [String], timeout: TimeInterval = timeout) -> Result<Void, Failure> {
    switch runCapturing(arguments: arguments, timeout: timeout) {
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
