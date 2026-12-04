// MessagesSettings.swift
// Brim
//
// Preferences of the Messages banner that are not shown in Settings.

import Foundation

extension AppSettings {
  static let messagesFileSendingKey = "messagesFileSending"

  /// Voice messages and the "+" attach button in the Messages reply bar. On by default;
  /// `defaults write <bundle id> messagesFileSending -bool false` hides both again.
  var messagesFileSendingEnabled: Bool {
    get { defaults.object(forKey: Self.messagesFileSendingKey) as? Bool ?? true }
    set { defaults.set(newValue, forKey: Self.messagesFileSendingKey) }
  }
}
