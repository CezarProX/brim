// MessagesTransport.swift
// Brim
//
// The plain (no-linking) reply transport for Messages. Routing between Messages and the web
// sessions lives in ReplyCoordinator.

import Foundation

@MainActor
protocol ReplyTransport: AnyObject {
  func send(_ text: String, to item: NotificationContent) async -> Result<Void, ReplyError>
  /// An attachment: a recorded voice message or a picked file. Only Messages can send one.
  func sendFile(_ file: URL, to item: NotificationContent) async -> Result<Void, ReplyError>
}

extension ReplyTransport {
  func sendFile(_ file: URL, to item: NotificationContent) async -> Result<Void, ReplyError> { .failure(.failed) }
}

/// Messages through AppleScript (see MessagesReply).
@MainActor
final class MessagesTransport: ReplyTransport {
  private let outbox: MessagesOutbox

  init(outbox: MessagesOutbox = .standard) { self.outbox = outbox }

  func send(_ text: String, to item: NotificationContent) async -> Result<Void, ReplyError> {
    await withCheckedContinuation { continuation in
      MessagesReply.send(text, to: item.title) { result in
        continuation.resume(returning: result.mapError(ReplyError.fromMessages))
      }
    }
  }

  /// The file goes out from the outbox folder (see MessagesOutbox for why it is staged there).
  func sendFile(_ file: URL, to item: NotificationContent) async -> Result<Void, ReplyError> {
    let staged: URL
    do { staged = try outbox.contains(file) ? file : outbox.stage(file) } catch { return .failure(.failed) }
    outbox.purge(olderThan: MessagesOutbox.keepFor)
    return await withCheckedContinuation { continuation in
      MessagesReply.send(file: staged, to: item.title) { result in
        continuation.resume(returning: result.mapError(ReplyError.fromMessages))
      }
    }
  }
}
