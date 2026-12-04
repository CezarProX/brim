import Foundation
import Testing

@testable import Brim

/// The usage store with its sources replaced: no keychain, network or `codex` process in tests.
@MainActor
@Suite(.serialized)
struct AgentUsageStoreTests {
  final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func hit(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }
    func count(_ name: String) -> Int { lock.withLock { counts[name] ?? 0 } }
    private var keyList: [String] = []
    func key(_ key: String) { lock.withLock { keyList.append(key) } }
    var keys: [String] { lock.withLock { keyList } }
    private var accessList: [ClaudeKeychainAccess] = []
    func access(_ access: ClaudeKeychainAccess) { lock.withLock { accessList.append(access) } }
    var accesses: [ClaudeKeychainAccess] { lock.withLock { accessList } }
  }

  /// Hands out queued answers, then repeats the last one.
  final class Script<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T]
    init(_ items: [T]) { self.items = items }
    func next() -> T { lock.withLock { items.count > 1 ? items.removeFirst() : items[0] } }
  }

  private let now = Date(timeIntervalSince1970: 1_796_300_000)

  private func usage(fiveHourUsed: Double, credits: Int? = nil) -> AgentPlanUsage {
    AgentPlanUsage(
      windows: [
        AgentUsageWindow(kind: .fiveHour, usedFraction: fiveHourUsed, resetsAt: now.addingTimeInterval(3600)),
        AgentUsageWindow(kind: .weekly, usedFraction: 0.2, resetsAt: now.addingTimeInterval(86400)),
      ], resetCredits: credits)
  }

  private func store(
    live: Bool, connected: Bool = false, calls: Calls, outcomes: [CodexResetOutcome] = [.reset], claudeAnswers: [AgentUsageState]? = nil,
    clock: @escaping () -> Date
  ) -> AgentUsageStore {
    let settings = DropletRender.isolatedSettings()
    settings.agentLiveUsageEnabled = live
    settings.agentClaudeKeychainConnected = connected
    let claude = Script(claudeAnswers ?? [.ready(usage(fiveHourUsed: 0.41))])
    let codex = usage(fiveHourUsed: 0.07, credits: 1)
    let resets = Script(outcomes)
    let sources = AgentUsageSources(
      claude: { access in calls.hit("claude"); calls.access(access); return claude.next() },
      codex: { calls.hit("codex"); return .ready(codex) },
      consumeCodexReset: { key in calls.hit("consume"); calls.key(key); return resets.next() })
    return AgentUsageStore(settings: settings, sources: sources, installed: { _ in true }, clock: clock)
  }

  @Test func nothingIsAskedUntilLiveUsageIsTurnedOn() async {
    let calls = Calls()
    let store = store(live: false, calls: calls, clock: { self.now })
    await store.refresh(force: true)
    #expect(calls.count("claude") == 0 && calls.count("codex") == 0)
    #expect(store.state(for: .claude) == .off)
    #expect(store.reading(for: .claude) == nil)
  }

  @Test func turnedOnItReadsEachAgent() async throws {
    let calls = Calls()
    let store = store(live: true, calls: calls, clock: { self.now })
    await store.refresh(force: true)
    #expect(calls.count("claude") == 1 && calls.count("codex") == 1)
    #expect(store.tools == [.claude, .codex])
    let reading = try #require(store.reading(for: .claude))
    #expect(abs(reading.fraction - 0.41) < 0.0001)
    #expect(store.reading(for: .cursor) == nil)
  }

  @Test func refreshesAreSpacedUnlessForced() async {
    let calls = Calls()
    var clock = now
    let store = store(live: true, calls: calls, clock: { clock })
    await store.refresh(force: true)
    clock = now.addingTimeInterval(20)
    await store.refresh(force: false)
    #expect(calls.count("claude") == 1)
    await store.refresh(force: true)
    #expect(calls.count("claude") == 2)
    clock = now.addingTimeInterval(20 + AgentUsageStore.minimumGap + 1)
    await store.refresh(force: false)
    #expect(calls.count("claude") == 3)
  }

  @Test func switchedOffAgentIsNotAsked() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, clock: { self.now })
    store.settings.setAgentEnabled("codex", false)
    await store.refresh(force: true)
    #expect(store.tools == [.claude])
    #expect(calls.count("codex") == 0)
  }

  @Test func usingAResetAsksCodexThenReadsAgain() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, clock: { self.now })
    await store.refresh(force: true)
    let outcome = await store.useCodexReset()
    #expect(outcome == .reset)
    #expect(calls.count("consume") == 1)
    #expect(calls.count("codex") == 2)
  }

  @Test func aResetThatDidNothingDoesNotReread() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, outcomes: [.nothingToReset], clock: { self.now })
    await store.refresh(force: true)
    #expect(await store.useCodexReset() == .nothingToReset)
    #expect(calls.count("codex") == 1)
  }

  @Test func aFailedReadKeepsTheLastAnswerForAWhile() {
    let good = AgentUsageState.ready(usage(fiveHourUsed: 0.3))
    let fresh = now.addingTimeInterval(-60)
    #expect(AgentUsageStore.merge(old: good, new: .unavailable("429"), answeredAt: fresh, now: now) == good)
    #expect(AgentUsageStore.merge(old: good, new: .signedOut, answeredAt: fresh, now: now) == .signedOut)
    #expect(AgentUsageStore.merge(old: nil, new: .unavailable("x"), answeredAt: nil, now: now) == .unavailable("x"))
    let stale = now.addingTimeInterval(-AgentUsageStore.keepLastGood - 1)
    #expect(AgentUsageStore.merge(old: good, new: .unavailable("429"), answeredAt: stale, now: now) == .unavailable("429"))
  }

  @Test func aRetriedResetReusesItsKeyUntilCodexAnswers() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, outcomes: [.failed, .alreadyRedeemed, .nothingToReset], clock: { self.now })
    await store.refresh(force: true)
    #expect(await store.useCodexReset() == .failed)
    #expect(await store.useCodexReset() == .alreadyRedeemed)
    #expect(calls.keys.count == 2 && calls.keys[0] == calls.keys[1], "a retry after no answer must reuse the key")
    #expect(calls.count("codex") == 2, "alreadyRedeemed means the reset happened: read again")
    _ = await store.useCodexReset()
    #expect(calls.keys[2] != calls.keys[0], "a new attempt gets a new key")
  }

  @Test func aPassedResetWithFailingReadsDoesNotPollEveryTick() async {
    let calls = Calls()
    var clock = now
    let store = store(
      live: true, calls: calls, claudeAnswers: [.ready(usage(fiveHourUsed: 0.4)), .unavailable("429")], clock: { clock })
    await store.refresh(force: true)
    clock = now.addingTimeInterval(3601)  // the 5-hour reset passed; Claude now answers 429
    await store.tick()
    #expect(calls.count("claude") == 2)
    for minute in 1...3 {
      clock = now.addingTimeInterval(3601 + Double(minute) * 61)
      await store.tick()
    }
    #expect(calls.count("claude") == 2, "one read per passed reset, then the normal interval")
  }

  @Test func aPassedResetMakesTheNextTickReadAgain() async {
    let calls = Calls()
    var clock = now
    let store = store(live: true, calls: calls, clock: { clock })
    await store.refresh(force: true)
    clock = now.addingTimeInterval(3601)  // the 5-hour window started over
    #expect(store.isDue)
    await store.tick()
    #expect(calls.count("claude") == 2)
  }

  // MARK: Connect

  @Test func withoutConnectingTheKeychainIsNotAllowed() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, claudeAnswers: [.needsConnect], clock: { self.now })
    await store.refresh(force: true)
    #expect(calls.accesses == [.notAllowed])
    #expect(store.state(for: .claude) == .needsConnect)
    #expect(!store.settings.agentClaudeKeychainConnected)
    #expect(!store.claudeConnectFailed, "not having connected yet is not a failure")
  }

  @Test func connectingReadsOnceWithTheUsersGoAheadAndIsRemembered() async {
    let calls = Calls()
    let store = store(
      live: true, calls: calls, claudeAnswers: [.needsConnect, .ready(usage(fiveHourUsed: 0.2))], clock: { self.now })
    await store.refresh(force: true)
    await store.connectClaude()
    #expect(calls.accesses == [.notAllowed, .connecting])
    #expect(store.settings.agentClaudeKeychainConnected)
    #expect(store.state(for: .claude) == .ready(usage(fiveHourUsed: 0.2)))
    await store.refresh(force: true)
    #expect(calls.accesses.last == .allowed, "later refreshes proceed without asking again")
  }

  @Test func aRefusedConnectIsNotRememberedAndSaysSo() async {
    let calls = Calls()
    let store = store(live: true, calls: calls, claudeAnswers: [.needsConnect], clock: { self.now })
    await store.connectClaude()
    #expect(!store.settings.agentClaudeKeychainConnected)
    #expect(store.claudeConnectFailed)
    #expect(store.state(for: .claude) == .needsConnect)
  }

  @Test func aLaterRefusalForgetsTheConnectionSoItDoesNotAskEveryRefresh() async {
    let calls = Calls()
    let store = store(live: true, connected: true, calls: calls, claudeAnswers: [.needsConnect], clock: { self.now })
    await store.refresh(force: true)
    #expect(calls.accesses == [.allowed])
    #expect(!store.settings.agentClaudeKeychainConnected)
    await store.refresh(force: true)
    #expect(calls.accesses.last == .notAllowed)
  }

  @Test func disconnectingStopsKeychainReads() async {
    let calls = Calls()
    let store = store(live: true, connected: true, calls: calls, clock: { self.now })
    store.disconnectClaude()
    #expect(!store.settings.agentClaudeKeychainConnected)
    await store.refresh(force: true)
    #expect(calls.accesses == [.notAllowed])
  }
}
