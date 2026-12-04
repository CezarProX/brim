// ReplyError.swift
// Brim
//
// Every way an inline reply can fail, with the short message the card shows under the field.
// Messages never carry the reply text or the chat name, so nothing private ends up in logs.

import Foundation

enum ReplyError: Error, Equatable, Sendable {
  case empty
  case notConnected(ReplyChannel)
  case notReady(ReplyChannel)
  case busy
  case chatNotFound
  case composerMissing
  case sendButtonMissing
  case unconfirmed
  case timeout
  case messagesAutomationDenied
  case messagesConversationMissing
  /// Messages reported the attachment's transfer as failed.
  case messagesFileNotSent
  /// Messages did not answer in time; the send may still go out, so the line says to check first.
  case messagesTimedOut
  case failed

  var message: String {
    switch self {
    case .empty: return L10n.tr("Nothing to send")
    case .notConnected(.telegram): return L10n.tr("Connect Telegram in Settings to reply")
    case .notConnected: return L10n.tr("Connect WhatsApp in Settings to reply")
    case .notReady(.telegram): return L10n.tr("Telegram Web is still loading. Try again in a moment.")
    case .notReady: return L10n.tr("WhatsApp Web is still loading. Try again in a moment.")
    case .busy: return L10n.tr("Another reply is sending. Try again.")
    case .chatNotFound: return L10n.tr("Couldn't find this chat")
    case .composerMissing: return L10n.tr("Couldn't type the reply")
    case .sendButtonMissing: return L10n.tr("Couldn't press Send")
    case .unconfirmed: return L10n.tr("Couldn't confirm the reply was sent")
    case .timeout: return L10n.tr("Timed out. Try again.")
    case .messagesAutomationDenied: return L10n.tr("Allow Brim to control Messages in System Settings")
    case .messagesConversationMissing: return L10n.tr("Couldn't find that conversation")
    case .messagesFileNotSent: return L10n.tr("Messages couldn't send it. Try again.")
    case .messagesTimedOut: return L10n.tr("Messages didn't answer. Check the chat before retrying.")
    case .failed: return L10n.tr("Couldn't send the reply")
    }
  }

  /// Maps an osascript failure from `MessagesReply` to a user-facing error.
  static func fromMessages(_ failure: MessagesReply.Failure) -> ReplyError {
    switch failure {
    case .empty: return .empty
    case .timedOut: return .messagesTimedOut
    case .scriptFailed(let detail):
      if detail.contains("-1743") { return .messagesAutomationDenied }
      if detail.contains("No conversation") { return .messagesConversationMissing }
      if detail.contains("couldn't send the file") { return .messagesFileNotSent }
      return .failed
    }
  }
}
