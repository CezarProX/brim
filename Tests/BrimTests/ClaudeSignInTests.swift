import Foundation
import Testing

@testable import Brim

/// Where Claude's sign-in is read from, and the "Connect" step in front of the Keychain. The readers are
/// fakes that count their calls, so the tests prove the Keychain secret is never read before the user connects.
@MainActor
struct ClaudeSignInTests {
  final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var timeouts: [TimeInterval] = []
    func hit(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }
    func count(_ name: String) -> Int { lock.withLock { counts[name] ?? 0 } }
    func timeout(_ value: TimeInterval) { lock.withLock { timeouts.append(value) } }
    var lastTimeout: TimeInterval? { lock.withLock { timeouts.last } }
  }

  private static func json(_ token: String) -> Data {
    Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","expiresAt":4102444800000}}"#.utf8)
  }

  private func readers(file: Data?, item: Bool, keychain: Data?, calls: Calls) -> ClaudeSignInReaders {
    ClaudeSignInReaders(
      file: { calls.hit("file"); return file },
      keychainItemExists: { calls.hit("exists"); return item },
      keychain: { timeout in calls.hit("keychain"); calls.timeout(timeout); return keychain })
  }

  @Test func theCredentialsFileIsReadSilentlyAndWinsOverTheKeychain() {
    let calls = Calls()
    let result = ClaudeSignIn.resolve(
      readers(file: Self.json("from-file"), item: true, keychain: Self.json("from-keychain"), calls: calls), access: .notAllowed)
    #expect(result == .credentials(ClaudeCredentials(accessToken: "from-file", expiresAt: Date(timeIntervalSince1970: 4_102_444_800))))
    #expect(calls.count("keychain") == 0 && calls.count("exists") == 0)
  }

  @Test func onlyAKeychainItemAsksTheUserToConnectWithoutReadingIt() {
    let calls = Calls()
    let result = ClaudeSignIn.resolve(readers(file: nil, item: true, keychain: Self.json("k"), calls: calls), access: .notAllowed)
    #expect(result == .needsConnect)
    #expect(calls.count("exists") == 1)
    #expect(calls.count("keychain") == 0)
  }

  @Test func afterConnectingTheKeychainIsRead() {
    let calls = Calls()
    let result = ClaudeSignIn.resolve(readers(file: nil, item: true, keychain: Self.json("k"), calls: calls), access: .allowed)
    #expect(result == .credentials(ClaudeCredentials(accessToken: "k", expiresAt: Date(timeIntervalSince1970: 4_102_444_800))))
    #expect(calls.count("keychain") == 1)
    #expect(calls.lastTimeout == ClaudeSignIn.backgroundTimeout)
  }

  @Test func pressingConnectWaitsLongerForAnAnswer() {
    let calls = Calls()
    _ = ClaudeSignIn.resolve(readers(file: nil, item: true, keychain: Self.json("k"), calls: calls), access: .connecting)
    #expect(calls.lastTimeout == ClaudeSignIn.connectTimeout)
    #expect(ClaudeSignIn.connectTimeout > ClaudeSignIn.backgroundTimeout)
  }

  @Test func aRefusedKeychainReadIsReportedSoTheConnectionIsForgotten() {
    let calls = Calls()
    #expect(ClaudeSignIn.resolve(readers(file: nil, item: true, keychain: nil, calls: calls), access: .allowed) == .keychainRefused)
    #expect(ClaudeSignIn.resolve(readers(file: nil, item: true, keychain: Data("junk".utf8), calls: calls), access: .connecting)
      == .keychainRefused)
  }

  @Test func noSignInAnywhereIsSignedOut() {
    let calls = Calls()
    #expect(ClaudeSignIn.resolve(readers(file: nil, item: false, keychain: nil, calls: calls), access: .allowed) == .none)
    #expect(calls.count("keychain") == 0)
    // A broken credentials file falls through to the Keychain rules.
    #expect(ClaudeSignIn.resolve(readers(file: Data("{}".utf8), item: true, keychain: nil, calls: calls), access: .notAllowed)
      == .needsConnect)
  }

  @Test func signInMapsToUsageStates() {
    #expect(ClaudeUsageSource.preflight(.none, now: .now) == .signedOut)
    #expect(ClaudeUsageSource.preflight(.needsConnect, now: .now) == .needsConnect)
    #expect(ClaudeUsageSource.preflight(.keychainRefused, now: .now) == .needsConnect)
    let expired = ClaudeCredentials(accessToken: "t", expiresAt: Date(timeIntervalSince1970: 10))
    #expect(ClaudeUsageSource.preflight(.credentials(expired), now: .now) == .signedOut)
    let good = ClaudeCredentials(accessToken: "t", expiresAt: nil)
    #expect(ClaudeUsageSource.preflight(.credentials(good), now: .now) == nil)
  }

  @Test func theConnectRingIsDottedAndSaysConnect() {
    let model = AgentUsageRingModel(state: .needsConnect, now: .now)
    #expect(model.style == .empty)
    #expect(model.caption == "Connect")
    #expect(!model.alert)
  }

  // MARK: Settings

  @Test func liveUsageIsOnByDefaultAndAnExplicitOffSurvives() {
    let settings = DropletRender.isolatedSettings()
    #expect(settings.agentLiveUsageEnabled)
    settings.agentLiveUsageEnabled = false
    #expect(!settings.agentLiveUsageEnabled)
  }

  @Test func aNewInstallIsNotConnectedToTheKeychain() {
    let settings = DropletRender.isolatedSettings()
    settings.seedClaudeKeychainConnection()
    #expect(!settings.agentClaudeKeychainConnected)
  }

  @Test func whoeverTurnedLiveUsageOnBeforeStaysConnected() {
    // In 1.1.0 turning live usage on already read the Keychain on every refresh.
    let settings = DropletRender.isolatedSettings()
    settings.defaults.set(true, forKey: "agents.usage.live")
    settings.seedClaudeKeychainConnection()
    #expect(settings.agentClaudeKeychainConnected)
    // Seeded once: a later off/on of live usage does not connect by itself.
    let fresh = DropletRender.isolatedSettings()
    fresh.seedClaudeKeychainConnection()
    fresh.agentLiveUsageEnabled = false
    fresh.agentLiveUsageEnabled = true
    fresh.seedClaudeKeychainConnection()
    #expect(!fresh.agentClaudeKeychainConnected)
  }
}
