import AppKit
import SwiftUI
import Testing

@testable import Brim

/// The Agents hub's states, rendered offscreen to `.context/renders/agents-hub-*.png` for comparison with the
/// reference frames. Usage comes from fixed fixtures, never from the real sources.
@MainActor
@Suite("Agents hub renders", .serialized)
struct AgentsHubRenderTests {
  private let size = CGSize(width: 616, height: 250)

  private func island<V: View>(_ view: V, height: CGFloat) -> some View {
    view
      .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 20)
      .frame(width: size.width, height: height, alignment: .top)
      .background(Color.black, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
      .foregroundStyle(IslandInk.primary)
      .environment(\.colorScheme, .dark)
  }

  private func render<V: View>(_ view: V, _ name: String, height: CGFloat? = nil) async throws {
    let target = CGSize(width: size.width, height: height ?? size.height)
    try await DropletRender.png(island(view, height: target.height), size: target, name: name, background: .black)
    let from = try DropletRender.url(name)
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent(".context/renders", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let to = folder.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: to)
    try FileManager.default.copyItem(at: from, to: to)
  }

  private func session(_ state: CodingAgentSession.State, steps: [String], file: String? = nil, tool: CodingAgentSession.Tool = .claude)
    -> CodingAgentSession
  {
    var session = CodingAgentSession(
      tool: tool, model: "Opus 5.5", state: state, steps: steps, lastMessage: "All four steps are done and the build is green.",
      outputTokens: 18_400, contextTokens: 90_000, turns: 3, started: .now.addingTimeInterval(-300), updated: .now,
      id: "/tmp/hub-\(tool.rawValue).jsonl", project: "screenshot app", currentFile: file)
    session.linesAdded = 52
    session.linesRemoved = 11
    return session
  }

  private func store(_ claude: AgentUsageState, _ codex: AgentUsageState, live: Bool = true) async -> AgentUsageStore {
    let settings = DropletRender.isolatedSettings()
    settings.agentLiveUsageEnabled = live
    let store = AgentUsageStore(
      settings: settings,
      sources: AgentUsageSources(claude: { claude }, codex: { codex }, consumeCodexReset: { _ in .nothingToReset }),
      installed: { _ in true })
    await store.refresh(force: true)
    return store
  }

  private func plan(fiveHour: Double?, weekly: Double?, fiveHourReset: TimeInterval = 4260, weeklyReset: TimeInterval = 2 * 86400,
                    credits: Int? = nil) -> AgentUsageState
  {
    var windows: [AgentUsageWindow] = []
    if let fiveHour { windows.append(AgentUsageWindow(kind: .fiveHour, usedFraction: fiveHour, resetsAt: .now.addingTimeInterval(fiveHourReset))) }
    if let weekly { windows.append(AgentUsageWindow(kind: .weekly, usedFraction: weekly, resetsAt: .now.addingTimeInterval(weeklyReset))) }
    return .ready(AgentPlanUsage(windows: windows, resetCredits: credits))
  }

  @Test func progressStates() async throws {
    let usage = await store(.signedOut, .signedOut)
    let status = AgentActivityModel()
    let steps = ["Editing Hero.swift", "Reading Notes.md"]
    var writing = session(.running("Editing Hero.swift"), steps: steps, file: "Hero.swift")
    writing.fileLinesAdded = 21
    writing.fileLinesRemoved = 5
    let coding = CodingAgentModel()
    coding.setSessionsForPreview([writing])
    try await render(AgentsHubView(coding: coding, status: status, usage: usage), "agents-hub-progress-writing.png")

    let build = ["Running swift build", "Writing Page.swift", "Editing Hero.swift", "Reading Notes.md"]
    coding.setSessionsForPreview([session(.running("Running swift build"), steps: build, file: "Page.swift")])
    try await render(AgentsHubView(coding: coding, status: status, usage: usage), "agents-hub-progress-command.png")

    coding.setSessionsForPreview([session(.waiting, steps: build, file: "Page.swift")])
    try await render(AgentsHubView(coding: coding, status: status, usage: usage), "agents-hub-progress-done.png")

    coding.setSessionsForPreview([session(.needsInput("Approve: Running swift build"), steps: build)])
    try await render(AgentsHubView(coding: coding, status: status, usage: usage), "agents-hub-progress-attention.png")

    var other = session(.running("Running shell"), steps: ["Running shell"], tool: .codex)
    other.project = "brim-site"
    coding.setSessionsForPreview([writing, other])
    coding.select(writing.id)
    try await render(AgentsHubView(coding: coding, status: status, usage: usage), "agents-hub-progress-two.png")

    coding.setSessionsForPreview([])
    try await render(AgentsHubView(coding: coding, status: status, usage: usage, mode: .progress), "agents-hub-idle.png", height: 330)
  }

  @Test func usageStates() async throws {
    let status = AgentActivityModel()
    let coding = CodingAgentModel()
    let mixed = await store(plan(fiveHour: 1, weekly: 0.4), plan(fiveHour: 0.07, weekly: 0.30, credits: 1))
    try await render(AgentsHubView(coding: coding, status: status, usage: mixed, mode: .usage), "agents-hub-usage.png")
    try await render(
      AgentsHubView(coding: coding, status: status, usage: mixed, mode: .usage, selectedAgent: .codex), "agents-hub-usage-codex.png")
    try await render(
      AgentsHubView(coding: coding, status: status, usage: mixed, mode: .usage, selectedAgent: .claude), "agents-hub-usage-claude.png")

    let weeklyOnly = await store(plan(fiveHour: nil, weekly: 0.29), .signedOut)
    try await render(AgentsHubView(coding: coding, status: status, usage: weeklyOnly, mode: .usage), "agents-hub-usage-signed-out.png")

    let off = await store(.signedOut, .signedOut, live: false)
    try await render(AgentsHubView(coding: coding, status: status, usage: off, mode: .usage), "agents-hub-usage-off.png")
  }
}
