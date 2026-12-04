import Foundation

/// How far Brim may go for Claude Code's sign-in in the Keychain.
enum ClaudeKeychainAccess: Equatable, Sendable {
  /// The user has not connected: the Keychain secret is not read.
  case notAllowed
  /// The user connected before: read it, without waiting long.
  case allowed
  /// The user just pressed Connect: read it and give macOS time for any question it asks.
  case connecting
}

/// The readers behind the sign-in, replaced in tests.
struct ClaudeSignInReaders: Sendable {
  var file: @Sendable () -> Data?
  /// Whether Claude Code's Keychain item exists. Reads its attributes only, never the secret.
  var keychainItemExists: @Sendable () -> Bool
  /// The item's secret; nil when it is missing, refused, or the wait ran out.
  var keychain: @Sendable (_ timeout: TimeInterval) -> Data?

  static func live(home: URL, environment: [String: String]) -> ClaudeSignInReaders {
    ClaudeSignInReaders(
      file: { try? Data(contentsOf: ClaudeCredentials.fileURL(home: home, environment: environment)) },
      keychainItemExists: { ClaudeKeychain.run(["find-generic-password", "-s", ClaudeKeychain.service], timeout: 5) != nil },
      keychain: { ClaudeKeychain.run(["find-generic-password", "-s", ClaudeKeychain.service, "-w"], timeout: $0) })
  }
}

/// Where Claude's sign-in comes from: the credentials file silently, the Keychain only once the user connected.
enum ClaudeSignIn: Equatable {
  case credentials(ClaudeCredentials)
  /// Only the Keychain item exists and the user has not connected yet.
  case needsConnect
  /// The user connected, but the Keychain did not hand the sign-in over.
  case keychainRefused
  case none

  static let backgroundTimeout: TimeInterval = 5
  static let connectTimeout: TimeInterval = 60

  static func resolve(_ readers: ClaudeSignInReaders, access: ClaudeKeychainAccess) -> ClaudeSignIn {
    if let data = readers.file(), let credentials = ClaudeCredentials.parse(data) { return .credentials(credentials) }
    guard readers.keychainItemExists() else { return .none }
    let timeout: TimeInterval
    switch access {
    case .notAllowed: return .needsConnect
    case .allowed: timeout = backgroundTimeout
    case .connecting: timeout = connectTimeout
    }
    guard let data = readers.keychain(timeout), let credentials = ClaudeCredentials.parse(data) else { return .keychainRefused }
    return .credentials(credentials)
  }
}

/// Claude Code's Keychain item, read through `/usr/bin/security`: the tool Claude Code writes the item with, and
/// the only app the item's access list trusts, so macOS has no reason to ask.
enum ClaudeKeychain {
  static let service = "Claude Code-credentials"

  /// The tool's output, or nil when it fails or does not answer within `timeout`.
  static func run(_ arguments: [String], timeout: TimeInterval) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    // A Keychain question nobody answers must not stall usage.
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
  }
}

extension AppSettings {
  private static let claudeConnectedKey = "agents.usage.claude.keychainConnected"

  /// The user pressed Connect and the Keychain read worked, so later refreshes read it without asking.
  var agentClaudeKeychainConnected: Bool {
    get { defaults.bool(forKey: Self.claudeConnectedKey) }
    set { defaults.set(newValue, forKey: Self.claudeConnectedKey) }
  }

  /// Once per install: whoever had turned live usage on in 1.1.0 already let Brim read the Keychain on
  /// every refresh, so they count as connected. Everyone else starts unconnected.
  func seedClaudeKeychainConnection() {
    guard defaults.object(forKey: Self.claudeConnectedKey) == nil else { return }
    agentClaudeKeychainConnected = defaults.object(forKey: "agents.usage.live") as? Bool == true
  }
}
