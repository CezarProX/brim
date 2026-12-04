import AppKit
import SwiftUI

/// Brand color, app and mascot per agent.
enum AgentBrand {
  static func color(_ tool: CodingAgentSession.Tool) -> Color {
    switch tool {
    case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
    case .codex: Color(red: 0.30, green: 0.80, blue: 0.72)
    case .cursor: Color(red: 0.56, green: 0.62, blue: 1.0)
    case .openCode: Color(red: 0.62, green: 0.88, blue: 0.40)
    case .antigravity: Color(red: 0.42, green: 0.60, blue: 1.0)
    }
  }

  /// Bundle identifiers to bring forward when the user taps a session, most specific first.
  static func bundleIDs(_ tool: CodingAgentSession.Tool) -> [String] {
    switch tool {
    case .claude: ["com.anthropic.claudefordesktop"]
    case .codex: ["com.openai.codex"]
    case .cursor: ["com.todesktop.230313mzl4w4u92"]
    case .openCode: ["ai.opencode.desktop", "com.anomaly.opencode"]
    case .antigravity: ["com.google.antigravity"]
    }
  }

  /// Terminals tried when an agent that normally lives in a terminal has no owning app of its own.
  static let terminalBundleIDs = [
    "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.Terminal",
  ]
}

/// The agent's recognisable mark: Claude's pixel mascot, the Codex mark, and each other agent's own app icon,
/// read at runtime from what the agent installed on this Mac (see `AgentMarkResolver`), with Brim's own
/// drawing of the mark when nothing is installed.
struct AgentMascot: View {
  let tool: CodingAgentSession.Tool
  var size: CGFloat = 20
  /// Previews and tests pin the drawing so they do not depend on what this Mac has installed.
  var vectorOnly = false

  var body: some View {
    mark
      .frame(width: size, height: size)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(tool.rawValue)
  }

  @ViewBuilder private var mark: some View {
    let source = vectorOnly ? .vector : AgentMarkImages.source(for: tool)
    if !vectorOnly, let image = AgentMarkImages.image(for: tool) {
      // App artwork carries a transparent margin around its tile; scaled so the tile fills the frame.
      Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        .scaleEffect(source.isAppArtwork ? Self.appArtworkScale : 1)
    } else {
      AgentVectorMark(tool: tool, size: size)
    }
  }

  /// macOS app icons leave about a tenth of their canvas empty on each side.
  static let appArtworkScale: CGFloat = 1.2
}
