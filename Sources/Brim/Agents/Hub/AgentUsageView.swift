import SwiftUI

/// One ring per agent with its mark inside, its name and what is left; tapping a ring shows that agent's
/// windows, when they reset and, for Codex, a banked reset to spend.
struct AgentUsageView: View {
  @ObservedObject var usage: AgentUsageStore
  @Binding var selected: CodingAgentSession.Tool?
  var now: Date = .now

  var body: some View {
    let tools = usage.tools
    VStack(spacing: 12) {
      if tools.isEmpty {
        Text("No agent usage to show").font(.system(size: 13)).foregroundStyle(IslandInk.secondary)
          .frame(maxWidth: .infinity, minHeight: 90)
      } else {
        HStack(alignment: .top, spacing: 30) {
          ForEach(tools, id: \.self) { tool in ring(tool) }
        }
        .frame(maxWidth: .infinity)
        if let selected, tools.contains(selected), case .ready(let plan) = usage.state(for: selected) {
          AgentUsageDetailView(tool: selected, detail: AgentUsageDetail(usage: plan, now: now), now: now, usage: usage)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else if !usage.settings.agentLiveUsageEnabled {
          offNote
        }
      }
    }
    .animation(.spring(duration: 0.35, bounce: 0.12), value: selected)
  }

  private func ring(_ tool: CodingAgentSession.Tool) -> some View {
    let state = usage.state(for: tool)
    let model = AgentUsageRingModel(state: state, now: now)
    let plan: AgentPlanUsage? = if case .ready(let plan) = state { plan } else { nil }
    let dimmed = selected != nil && selected != tool
    return VStack(spacing: 7) {
      Button {
        if state == .off {
          turnOn()
        } else if plan != nil {
          selected = selected == tool ? nil : tool
        } else {
          usage.refresh(force: true)
        }
      } label: {
        AgentUsageRingView(tool: tool, style: model.style, credits: plan?.resetCredits ?? 0, selected: selected == tool)
          .frame(width: 66, height: 66)
          .contentShape(Circle())
      }
      .buttonStyle(IslandPressStyle(pressedScale: 0.94))
      .help(help(tool, state: state))
      .accessibilityLabel(tool.shortName)
      .accessibilityValue(model.caption)
      if selected == nil {
        VStack(spacing: 1) {
          Text(tool.shortName).font(.system(size: 13, weight: .semibold)).foregroundStyle(IslandInk.primary)
          caption(model)
        }
        .transition(.opacity)
      }
    }
    .opacity(dimmed ? 0.4 : 1)
  }

  @ViewBuilder private func caption(_ model: AgentUsageRingModel) -> some View {
    HStack(spacing: 4) {
      if model.alert { Image(systemName: "clock.fill").font(.system(size: 10, weight: .bold)) }
      Text(model.caption).monospacedDigit()
    }
    .font(.system(size: 12, weight: model.alert ? .semibold : .medium))
    .foregroundStyle(model.alert ? Color(red: 1, green: 0.36, blue: 0.33) : IslandInk.secondary)
  }

  /// Before anything is asked: what turning it on does, and the switch.
  private var offNote: some View {
    HStack(spacing: 10) {
      Text("Limits come from each agent's own sign-in. Only Anthropic and OpenAI are asked.")
        .font(.system(size: 12)).foregroundStyle(IslandInk.tertiary).lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      Button(L10n.tr("Turn on")) { turnOn() }
        .buttonStyle(IslandPillStyle(prominent: true, tint: .blue))
    }
    .frame(maxWidth: 440)
  }

  private func turnOn() {
    usage.settings.agentLiveUsageEnabled = true
    usage.refresh(force: true)
  }

  private func help(_ tool: CodingAgentSession.Tool, state: AgentUsageState) -> String {
    switch state {
    case .off: L10n.tr("Show this agent's plan limits, read with its own sign-in")
    case .loading: L10n.tr("Checking usage…")
    case .signedOut:
      tool == .claude ? L10n.tr("Sign in to Claude Code (run claude in Terminal), then refresh.")
        : L10n.tr("Sign in to Codex (run codex login in Terminal), then refresh.")
    case .unavailable(let message): message
    case .ready: L10n.tr("Show the limits")
    }
  }
}

/// The ring itself: what is left in the agent's color, dark red when a limit is spent, dotted without data.
struct AgentUsageRingView: View {
  let tool: CodingAgentSession.Tool
  let style: AgentUsageRingModel.Style
  var credits = 0
  var selected = false
  private let line: CGFloat = 4.5

  static let spent = Color(red: 0.42, green: 0.07, blue: 0.07)

  var body: some View {
    ZStack {
      switch style {
      case .ring(let remaining):
        Circle().stroke(AgentBrand.color(tool).opacity(0.18), lineWidth: line)
        Circle().trim(from: 0, to: max(0.015, remaining))
          .stroke(AgentBrand.color(tool), style: StrokeStyle(lineWidth: line, lineCap: .round))
          .rotationEffect(.degrees(-90))
      case .exhausted:
        Circle().stroke(Self.spent, lineWidth: line)
      case .empty:
        Circle().stroke(Color.white.opacity(0.32), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 6.5]))
      }
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07))
        .frame(width: 36, height: 36)
      AgentMascot(tool: tool, size: 22)
        .opacity(style == .exhausted ? 0.75 : 1)
    }
    .padding(line / 2)
    .overlay(alignment: .topTrailing) {
      if credits > 0 {
        Image(systemName: "arrow.counterclockwise").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
          .frame(width: 19, height: 19).background(Color(red: 0.25, green: 0.55, blue: 1), in: Circle())
          .overlay(Circle().stroke(Color.black, lineWidth: 2))
          .offset(x: 2, y: -2)
          .help(credits == 1 ? L10n.tr("1 banked reset") : L10n.tr("%lld banked resets", credits))
      }
    }
  }
}

/// "5-hour limit ▬ 93% left · Weekly ▬ 70% left", then when it resets and the banked reset.
struct AgentUsageDetailView: View {
  let tool: CodingAgentSession.Tool
  let detail: AgentUsageDetail
  let now: Date
  @ObservedObject var usage: AgentUsageStore
  @State private var confirming = false
  @State private var working = false
  @State private var outcome: CodexResetOutcome?

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 18) {
        ForEach(detail.rows, id: \.title) { row in
          HStack(spacing: 8) {
            Text(row.title).font(.system(size: 13)).foregroundStyle(IslandInk.secondary)
            bar(row)
            Text(row.caption).font(.system(size: 13, weight: .semibold)).monospacedDigit()
              .foregroundStyle(row.exhausted ? Color(red: 1, green: 0.36, blue: 0.33) : IslandInk.primary)
          }
        }
        if detail.rows.isEmpty {
          Text("No limits reported").font(.system(size: 13)).foregroundStyle(IslandInk.secondary)
        }
      }
      HStack(spacing: 10) {
        if let resetsAt = detail.resetsAt {
          Text(L10n.tr("Resets %@", AgentUsageFormat.resetTime(resetsAt, now: now)))
            .font(.system(size: 12, weight: .medium)).foregroundStyle(IslandInk.secondary)
        }
        if let outcome {
          Text(outcome.message).font(.system(size: 12, weight: .semibold)).foregroundStyle(IslandInk.primary)
        } else if tool == .codex, detail.canUseReset {
          resetButton
        }
      }
    }
  }

  private func bar(_ row: AgentUsageDetail.Row) -> some View {
    ZStack(alignment: .leading) {
      Capsule().fill(Color.white.opacity(0.12))
      Capsule().fill(row.exhausted ? AgentUsageRingView.spent : AgentBrand.color(tool))
        .frame(width: max(3, 56 * row.remaining))
    }
    .frame(width: 56, height: 5)
  }

  /// Spends a banked Codex reset: a first tap asks, a second within a few seconds confirms.
  private var resetButton: some View {
    Button {
      guard confirming else {
        confirming = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { confirming = false }
        return
      }
      working = true
      Task {
        let result = await usage.useCodexReset()
        working = false
        confirming = false
        outcome = result
      }
    } label: {
      Text(confirming ? L10n.tr("Confirm reset") : L10n.tr("Use reset"))
        .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
        .padding(.horizontal, 14).frame(height: 26)
        .background(confirming ? Color.orange : Color(red: 0.22, green: 0.45, blue: 0.75), in: Capsule())
        .opacity(working ? 0.5 : 1)
        .contentShape(Capsule())
    }
    .buttonStyle(IslandPressStyle(pressedScale: 0.94))
    .disabled(working)
    .help(L10n.tr("Spend one banked Codex reset to start your limits over"))
  }
}
