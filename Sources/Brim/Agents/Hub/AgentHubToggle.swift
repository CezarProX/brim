import SwiftUI

/// The hub's two views.
enum AgentHubMode: String, CaseIterable {
  case progress, usage

  var symbol: String {
    switch self {
    case .progress: "list.bullet"
    case .usage: "gauge.with.dots.needle.50percent"
    }
  }

  var title: String {
    switch self {
    case .progress: L10n.tr("Progress")
    case .usage: L10n.tr("Usage")
    }
  }
}

/// Two-state switch in the hub's top-right corner: step list or usage.
struct AgentHubToggle: View {
  @Binding var mode: AgentHubMode
  @Namespace private var knob

  var body: some View {
    HStack(spacing: 2) {
      ForEach(AgentHubMode.allCases, id: \.self) { item in
        Button {
          withAnimation(.spring(duration: 0.3, bounce: 0.15)) { mode = item }
        } label: {
          Image(systemName: item.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(mode == item ? IslandInk.primary : IslandInk.tertiary)
            .frame(width: 30, height: 26)
            .background {
              if mode == item {
                Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "knob", in: knob)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.9))
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(mode == item ? .isSelected : [])
      }
    }
    .padding(2)
    .background(Color.white.opacity(0.08), in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
  }
}

extension CodingAgentSession.Tool {
  /// The name the hub prints next to the mark: "Claude", "Codex".
  var shortName: String { self == .claude ? "Claude" : rawValue }
}
