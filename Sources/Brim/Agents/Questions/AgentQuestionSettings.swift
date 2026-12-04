import Foundation

extension AppSettings {
  /// Off until the user switches it on in Settings > Agents; hooks installed earlier then do nothing.
  var agentQuestionsEnabled: Bool {
    get { defaults.object(forKey: "agents.questions.enabled") as? Bool ?? false }
    set { defaults.set(newValue, forKey: "agents.questions.enabled") }
  }
}

extension AppSettings {
  /// Voice messages and the "+" attach button in the Messages reply bar. Off until sending a file to
  /// Messages has been confirmed on a real conversation; `defaults write … messagesFileSending -bool true` turns it on.
  var messagesFileSendingEnabled: Bool {
    get { defaults.object(forKey: "messagesFileSending") as? Bool ?? false }
    set { defaults.set(newValue, forKey: "messagesFileSending") }
  }
}
