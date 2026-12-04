import SwiftUI

/// The opened widget's header icon: for Agents, the mark of the agent the hub is showing; otherwise, and when
/// no agent is live, the widget's own icon.
enum AgentsHeaderMark {
  static func tool(for session: CodingAgentSession?, now: Date = .now) -> CodingAgentSession.Tool? {
    session.flatMap { $0.isLive(now: now) ? $0.tool : nil }
  }
}

struct IslandWidgetHeaderIcon: View {
  let tile: IslandWidgetTile
  var size: CGFloat

  var body: some View {
    if tile == .agents {
      AgentsWidgetHeaderIcon(tile: tile, size: size)
    } else {
      IslandWidgetIcon(tile: tile, size: size)
    }
  }
}

private struct AgentsWidgetHeaderIcon: View {
  let tile: IslandWidgetTile
  let size: CGFloat
  @ObservedObject private var coding = CodingAgentModel.shared

  var body: some View {
    if let tool = AgentsHeaderMark.tool(for: coding.session) {
      AgentMascot(tool: tool, size: size)
    } else {
      IslandWidgetIcon(tile: tile, size: size)
    }
  }
}
