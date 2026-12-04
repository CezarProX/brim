import Foundation
import Testing

@testable import Brim

/// Which artwork each agent's mark comes from, in order: art already on this Mac, then the agent's own
/// installed app, then Brim's own drawing. The lookups are fakes, so this never depends on what this Mac has.
struct AgentMarkTests {
  private let clawd = URL(fileURLWithPath: "/ext/anthropic.claude-code-2/resources/clawd.svg")

  private func lookup(clawd: URL? = nil, apps: [String: URL] = [:], files: Set<String> = []) -> AgentMarkLookup {
    AgentMarkLookup(
      clawd: { clawd },
      appURL: { apps[$0] },
      fileExists: { files.contains($0.path) })
  }

  @Test func claudeIsAlwaysTheMascotNeverTheAppIcon() {
    let claudeApp = URL(fileURLWithPath: "/Applications/Claude.app")
    let withArt = lookup(clawd: clawd, apps: ["com.anthropic.claudefordesktop": claudeApp])
    #expect(AgentMarkResolver.resolve(.claude, lookup: withArt) == .claudeArt(clawd))
    // Without the editor extension, Brim's own pixel drawing of the mascot, not Claude.app's icon.
    let appOnly = lookup(apps: ["com.anthropic.claudefordesktop": claudeApp])
    #expect(AgentMarkResolver.resolve(.claude, lookup: appOnly) == .vector)
  }

  @Test func codexUsesTheCodexArtInsideItsAppNotTheAppIcon() {
    // On this kind of Mac the Codex app identifies as com.openai.codex but is named ChatGPT, and its icon is
    // ChatGPT's. The Codex mark is the image the app ships for itself.
    let app = URL(fileURLWithPath: "/Applications/ChatGPT.app")
    let light = app.appendingPathComponent("Contents/Resources/icon-codex-light.png")
    let dark = app.appendingPathComponent("Contents/Resources/icon-codex-dark-color.png")
    let both = lookup(apps: ["com.openai.codex": app], files: [light.path, dark.path])
    #expect(AgentMarkResolver.resolve(.codex, lookup: both) == .bundledImage(light))
    let darkOnly = lookup(apps: ["com.openai.codex": app], files: [dark.path])
    #expect(AgentMarkResolver.resolve(.codex, lookup: darkOnly) == .bundledImage(dark))
    let neither = lookup(apps: ["com.openai.codex": app])
    #expect(AgentMarkResolver.resolve(.codex, lookup: neither) == .vector)
  }

  @Test func aCodexNamedAppUsesItsOwnIcon() {
    let app = URL(fileURLWithPath: "/Applications/Codex.app")
    #expect(AgentMarkResolver.resolve(.codex, lookup: lookup(apps: ["com.openai.codex": app])) == .appIcon(app))
  }

  @Test func theOtherAgentsUseTheirInstalledAppThenTheDrawing() {
    let cursor = URL(fileURLWithPath: "/Applications/Cursor.app")
    let anti = URL(fileURLWithPath: "/Applications/Antigravity.app")
    let open = URL(fileURLWithPath: "/Applications/OpenCode.app")
    let installed = lookup(apps: [
      "com.todesktop.230313mzl4w4u92": cursor, "com.google.antigravity": anti, "com.anomaly.opencode": open,
    ])
    #expect(AgentMarkResolver.resolve(.cursor, lookup: installed) == .appIcon(cursor))
    #expect(AgentMarkResolver.resolve(.antigravity, lookup: installed) == .appIcon(anti))
    // The second OpenCode bundle id is tried when the first is missing.
    #expect(AgentMarkResolver.resolve(.openCode, lookup: installed) == .appIcon(open))
    for tool in [CodingAgentSession.Tool.cursor, .antigravity, .openCode] {
      #expect(AgentMarkResolver.resolve(tool, lookup: lookup()) == .vector)
    }
  }

  @Test func appArtwork() {
    #expect(AgentMarkSource.vector.isAppArtwork == false)
    #expect(AgentMarkSource.claudeArt(clawd).isAppArtwork == false)
    #expect(AgentMarkSource.appIcon(URL(fileURLWithPath: "/A.app")).isAppArtwork)
    #expect(AgentMarkSource.bundledImage(URL(fileURLWithPath: "/a.png")).isAppArtwork)
  }

  @Test func widgetHeaderShowsTheLiveAgentOrNothing() {
    func session(updated: Date, state: CodingAgentSession.State) -> CodingAgentSession {
      CodingAgentSession(
        tool: .codex, model: nil, state: state, steps: [], lastMessage: nil, outputTokens: 0, contextTokens: 0, turns: 1,
        started: updated, updated: updated, id: "/codex", project: nil)
    }
    #expect(AgentsHeaderMark.tool(for: session(updated: .now, state: .running("x"))) == .codex)
    #expect(AgentsHeaderMark.tool(for: nil) == nil)
    // A session that ended a day ago is not "the agent currently shown": the widget's own icon comes back.
    #expect(AgentsHeaderMark.tool(for: session(updated: .now.addingTimeInterval(-86_400), state: .done)) == nil)
  }
}
