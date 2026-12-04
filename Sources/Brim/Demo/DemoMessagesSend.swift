// DemoMessagesSend.swift
// Brim
//
// The `sendtext` / `sendfile` demo commands: a REAL send through `MessagesReply`, the same functions
// the reply bar uses, without the island UI and without the demo's pretend transport. Only reachable
// while Brim runs with `--demo` (DemoController listens for commands only then). The outcome goes to
// the unified log (subsystem io.github.cezarprox.brim, category demo-send) and to the log file named
// in the command, as one line: "OK <verb>" or "FAILED <verb>: <exact failure>".

import Foundation
import os

@MainActor
enum DemoMessagesSend {
  private static let log = Logger(subsystem: "io.github.cezarprox.brim", category: "demo-send")

  static func text(_ text: String, to recipient: String, log file: URL) {
    guard DemoController.isRequested else { return }
    log.notice("sendtext started")
    MessagesReply.send(text, to: recipient) { result in report("sendtext", result, to: file) }
  }

  /// Stages the file into the Messages outbox (as the reply bar does), then sends the staged copy.
  static func file(_ source: URL, to recipient: String, log file: URL) {
    guard DemoController.isRequested else { return }
    let outbox = MessagesOutbox.standard
    let staged: URL
    do {
      staged = try outbox.contains(source) ? source : outbox.stage(source)
    } catch {
      return write("FAILED sendfile: couldn't stage \(source.path): \(error.localizedDescription)", to: file)
    }
    log.notice("sendfile started: \(staged.lastPathComponent, privacy: .public)")
    MessagesReply.send(file: staged, to: recipient) { result in report("sendfile", result, to: file) }
  }

  private static func report(_ verb: String, _ result: Result<Void, MessagesReply.Failure>, to file: URL) {
    write(DemoMessagesSendLine.make(verb, result), to: file)
  }

  private static func write(_ line: String, to file: URL) {
    log.notice("\(line, privacy: .public)")
    do {
      try (line + "\n").write(to: file, atomically: true, encoding: .utf8)
    } catch {
      log.error("couldn't write the result to \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
  }
}

/// The result line: "OK <verb>", or "FAILED <verb>: <raw failure> -> <what the banner would say>".
enum DemoMessagesSendLine {
  static func make(_ verb: String, _ result: Result<Void, MessagesReply.Failure>) -> String {
    switch result {
    case .success: return "OK \(verb)"
    case .failure(let failure): return "FAILED \(verb): \(failure) -> \(ReplyError.fromMessages(failure).message)"
    }
  }
}
