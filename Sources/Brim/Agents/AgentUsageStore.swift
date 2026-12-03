import Foundation
import SwiftUI

/// Where each agent's plan usage is read from. Replaced in tests so they never touch the keychain,
/// the network or a `codex` process.
struct AgentUsageSources: Sendable {
  var claude: @Sendable () async -> AgentUsageState
  var codex: @Sendable () async -> AgentUsageState
  /// Spends one banked reset; the argument is the attempt's idempotency key.
  var consumeCodexReset: @Sendable (String) async -> CodexResetOutcome

  static let live = AgentUsageSources(
    claude: { await ClaudeUsageSource.fetch() },
    codex: { await CodexUsageSource.fetch() },
    consumeCodexReset: { await CodexUsageSource.consumeReset(idempotencyKey: $0) })
}

/// Plan usage per agent, as each agent reports it for the signed-in account: Claude from Anthropic's usage
/// endpoint with Claude Code's own sign-in, Codex from `codex app-server`. Nothing is asked until the user
/// turns live usage on.
@MainActor
final class AgentUsageStore: ObservableObject {
  static let shared = AgentUsageStore()
  /// Agents Brim can read plan usage for.
  static let supported: [CodingAgentSession.Tool] = [.claude, .codex]
  /// Automatic reads are at least this far apart; the refresh button skips the wait.
  static let minimumGap: TimeInterval = 60
  /// How often usage is read while the HUD runs.
  static let interval: TimeInterval = 300
  /// How long a good answer stands in for failed reads before the ring says it is unavailable.
  static let keepLastGood: TimeInterval = 900

  @Published private(set) var states: [CodingAgentSession.Tool: AgentUsageState] = [:]
  @Published private(set) var refreshing = false
  let settings: AppSettings
  private let sources: AgentUsageSources
  private let installed: (CodingAgentSession.Tool) -> Bool
  private let clock: () -> Date
  private var lastRead: Date?
  /// When each agent last answered with real figures.
  private var answeredAt: [CodingAgentSession.Tool: Date] = [:]
  /// Resets already reacted to, so a passed reset triggers one read, not one per tick.
  private var handledResets: Set<Date> = []
  /// The reset attempt in flight or not yet confirmed; reused until Codex gives a definite outcome.
  private var pendingResetKey: String?
  private var alerted: [CodingAgentSession.Tool: Set<Double>] = [:]
  private var timer: Timer?

  init(
    settings: AppSettings = .shared, sources: AgentUsageSources = .live,
    installed: @escaping (CodingAgentSession.Tool) -> Bool = { AgentDetection.isInstalled($0) }, clock: @escaping () -> Date = { .now }
  ) {
    self.settings = settings
    self.sources = sources
    self.installed = installed
    self.clock = clock
  }

  /// The agents the usage view shows: supported, followed, and present on this Mac.
  var tools: [CodingAgentSession.Tool] {
    Self.supported.filter { settings.agentEnabled($0.settingsID) && installed($0) }
  }

  func state(for tool: CodingAgentSession.Tool) -> AgentUsageState {
    guard settings.agentLiveUsageEnabled else { return .off }
    return states[tool] ?? .loading
  }

  /// The compact ring around an agent's icon: the used share of its tightest window.
  func reading(for tool: CodingAgentSession.Tool) -> UsageReading? {
    guard settings.agentUsageRingEnabled, case .ready(let usage) = state(for: tool) else { return nil }
    return usage.reading(now: clock())
  }

  func start() {
    guard timer == nil else { return }
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: Self.minimumGap, repeats: true) { [weak self] _ in
      Task { @MainActor in await self?.tick() }
    }
  }

  func stop() {
    timer?.invalidate()
    timer = nil
  }

  /// Fire-and-forget read for settings and buttons.
  func refresh(force: Bool = false) {
    Task { await refresh(force: force) }
  }

  /// A read is due when the interval passed or a window the user is looking at has reset.
  var isDue: Bool {
    guard let lastRead else { return true }
    let now = clock()
    if now.timeIntervalSince(lastRead) >= Self.interval { return true }
    return !freshResets(now: now).isEmpty && now.timeIntervalSince(lastRead) >= Self.minimumGap
  }

  private func freshResets(now: Date) -> Set<Date> {
    var passed: Set<Date> = []
    for case .ready(let usage) in states.values {
      for window in usage.windows { if let reset = window.resetsAt, reset <= now { passed.insert(reset) } }
    }
    return passed.subtracting(handledResets)
  }

  func tick() async {
    guard isDue else { return }
    handledResets.formUnion(freshResets(now: clock()))
    await refresh(force: true)
  }

  func refresh(force: Bool) async {
    guard settings.agentLiveUsageEnabled else {
      states = [:]
      return
    }
    let now = clock()
    if !force, let lastRead, now.timeIntervalSince(lastRead) < Self.minimumGap { return }
    guard !refreshing else { return }
    refreshing = true
    lastRead = now
    defer { refreshing = false }
    let tools = tools
    let sources = sources
    var next: [CodingAgentSession.Tool: AgentUsageState] = [:]
    await withTaskGroup(of: (CodingAgentSession.Tool, AgentUsageState).self) { group in
      for tool in tools {
        group.addTask {
          switch tool {
          case .claude: return (tool, await sources.claude())
          case .codex: return (tool, await sources.codex())
          default: return (tool, .unavailable(""))
          }
        }
      }
      for await (tool, state) in group { next[tool] = state }
    }
    for (tool, state) in next {
      if case .ready = state { answeredAt[tool] = now }
      next[tool] = Self.merge(old: states[tool], new: state, answeredAt: answeredAt[tool], now: now)
    }
    if states != next { states = next }
    raiseAlerts()
  }

  /// A failed read (offline, rate-limited) keeps the last good answer for a while instead of blanking the ring;
  /// past `keepLastGood` the old figures are no longer shown as current.
  static func merge(old: AgentUsageState?, new: AgentUsageState, answeredAt: Date?, now: Date) -> AgentUsageState {
    guard case .unavailable = new, case .ready = old, let old, let answeredAt, now.timeIntervalSince(answeredAt) < keepLastGood
    else { return new }
    return old
  }

  /// Spends one banked Codex reset, then reads again so the rings show the fresh windows.
  func useCodexReset() async -> CodexResetOutcome {
    let key = pendingResetKey ?? UUID().uuidString
    pendingResetKey = key
    let outcome = await sources.consumeCodexReset(key)
    // Only a failure to reach Codex leaves the attempt open; any answer from Codex closes it.
    if outcome != .failed { pendingResetKey = nil }
    if outcome == .reset || outcome == .alreadyRedeemed { await refresh(force: true) }
    return outcome
  }

  private func raiseAlerts() {
    guard settings.agentUsageAlertsEnabled else { return }
    for tool in Self.supported {
      guard let reading = reading(for: tool) else { alerted[tool] = []; continue }
      let outcome = UsageAlertPolicy.evaluate(fraction: reading.fraction, alerted: alerted[tool] ?? [])
      alerted[tool] = outcome.alerted
      guard let level = outcome.fire else { continue }
      let critical = level >= 0.95
      IslandFlashCenter.shared.show(
        L10n.tr("%@ %lld%% used", tool.rawValue, reading.percent), symbol: critical ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.67percent",
        tint: critical ? .red : .orange, value: reading.fraction, duration: 4)
    }
  }
}

/// Transcript files changed recently, for the Codex log fallback.
enum AgentSessionFiles {
  struct File { let url: URL; let modified: Date }

  static func recent(in root: URL, within seconds: TimeInterval, now: Date) -> [File] {
    guard
      let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
    else { return [] }
    var files: [File] = []
    for case let url as URL in enumerator where url.pathExtension == "jsonl" {
      if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
        now.timeIntervalSince(modified) < seconds
      {
        files.append(File(url: url, modified: modified))
      }
    }
    return files
  }
}

extension AppSettings {
  /// Ask Claude and Codex for this account's plan limits. Off until the user turns it on, because it
  /// contacts each vendor with the agent's own sign-in.
  var agentLiveUsageEnabled: Bool {
    get { defaults.bool(forKey: "agents.usage.live") }
    set { defaults.set(newValue, forKey: "agents.usage.live") }
  }
}
