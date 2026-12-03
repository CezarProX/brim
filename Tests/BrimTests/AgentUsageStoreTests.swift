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
  }

  private let now = Date(timeIntervalSince1970: 1_796_300_000)

  private func usage(fiveHourUsed: Double, credits: Int? = nil) -> AgentPlanUsage {
    AgentPlanUsage(
      windows: [
        AgentUsageWindow(kind: .fiveHour, usedFraction: fiveHourUsed, resetsAt: now.addingTimeInterval(3600)),
        AgentUsageWindow(kind: .weekly, usedFraction: 0.2, resetsAt: now.addingTimeInterval(86400)),
      ], resetCredits: credits)
  }

  private func store(live: Bool, calls: Calls, outcome: CodexResetOutcome = .reset, clock: @escaping () -> Date) -> AgentUsageStore {
    let settings = DropletRender.isolatedSettings()
    settings.agentLiveUsageEnabled = live
    let claude = usage(fiveHourUsed: 0.41)
    let codex = usage(fiveHourUsed: 0.07, credits: 1)
    let sources = AgentUsageSources(
      claude: { calls.hit("claude"); return .ready(claude) },
      codex: { calls.hit("codex"); return .ready(codex) },
      consumeCodexReset: { calls.hit("consume"); return outcome })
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
    let store = store(live: true, calls: calls, outcome: .nothingToReset, clock: { self.now })
    await store.refresh(force: true)
    #expect(await store.useCodexReset() == .nothingToReset)
    #expect(calls.count("codex") == 1)
  }

  @Test func aFailedReadKeepsTheLastAnswer() {
    let good = AgentUsageState.ready(usage(fiveHourUsed: 0.3))
    #expect(AgentUsageStore.merge(old: good, new: .unavailable("429")) == good)
    #expect(AgentUsageStore.merge(old: good, new: .signedOut) == .signedOut)
    #expect(AgentUsageStore.merge(old: nil, new: .unavailable("x")) == .unavailable("x"))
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
}
