import SwiftUI

/// The agent's name and state for the hub header: mark, "Claude", "● Working". Opens the session's app.
struct AgentProgressHeader: View {
  let session: CodingAgentSession
  @State private var hovered = false

  var body: some View {
    Button { CodingAgentLocator.open(session) } label: {
      HStack(spacing: 8) {
        AgentMascot(tool: session.tool, size: 20)
        Text(session.tool.shortName).font(.system(size: 14, weight: .semibold)).foregroundStyle(IslandInk.primary)
        HStack(spacing: 5) {
          Circle().fill(tint).frame(width: 6, height: 6)
          Text(status).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
        }
        if let detail = session.title ?? session.project {
          Text(detail).font(.system(size: 12)).foregroundStyle(IslandInk.tertiary).lineLimit(1).truncationMode(.tail)
        }
        Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold))
          .foregroundStyle(IslandInk.tertiary).opacity(hovered ? 1 : 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(IslandPressStyle(pressedScale: 0.97))
    .onHover { hovered = $0 }
    .help("Open the app this session runs in")
    .accessibilityLabel(L10n.tr("%@, %@", session.tool.shortName, status))
  }

  /// Working while it runs, Done once its turn is over, Needs you when it waits on an answer.
  private var status: String {
    session.needsAttention ? L10n.tr("Needs you") : session.isWorking ? L10n.tr("Working") : L10n.tr("Done")
  }

  private var tint: Color {
    session.needsAttention ? .orange : session.isWorking ? AgentBrand.color(session.tool) : .green
  }
}

/// The step list on the left and the file being written on the right, then the other live sessions.
struct AgentProgressView: View {
  let session: CodingAgentSession
  var sessions: [CodingAgentSession] = []
  var onSelect: (String) -> Void = { _ in }

  private var tint: Color { AgentBrand.color(session.tool) }
  private var others: [CodingAgentSession] { sessions.filter { $0.id != session.id } }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 14) {
        steps.frame(maxWidth: .infinity, alignment: .topLeading)
        AgentFileCardView(card: AgentFileCard(session: session), session: session, tint: tint)
          .frame(width: 236, height: 112)
      }
      if !others.isEmpty { switcher }
    }
    .animation(.spring(duration: 0.4, bounce: 0.1), value: session.steps)
    .animation(.spring(duration: 0.4, bounce: 0.1), value: session.id)
  }

  @ViewBuilder private var steps: some View {
    let list = AgentStepList.steps(for: session, limit: others.isEmpty ? 4 : 3)
    if list.isEmpty {
      Text(session.lastMessage ?? L10n.tr("Thinking…"))
        .font(.system(size: 13)).foregroundStyle(IslandInk.secondary).lineLimit(4)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      VStack(alignment: .leading, spacing: 9) {
        ForEach(Array(list.enumerated()), id: \.offset) { _, step in
          HStack(spacing: 10) {
            mark(step.mark)
            Text(AgentStepList.localized(original(step)))
              .font(.system(size: 14, weight: step.mark == .done ? .regular : .medium))
              .foregroundStyle(step.mark == .done ? IslandInk.primary.opacity(0.85) : IslandInk.primary)
              .lineLimit(1).truncationMode(.middle)
          }
          .transition(.islandDrop)
        }
      }
    }
  }

  /// The parser's own string for a derived step, so translation works from the English original.
  private func original(_ step: AgentStep) -> String {
    session.steps.first { AgentStepList.imperative($0) == step.title } ?? step.title
  }

  @ViewBuilder private func mark(_ mark: AgentStep.Mark) -> some View {
    Group {
      switch mark {
      case .done: Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(tint)
      case .current: Image(systemName: "play.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
      case .blocked: Image(systemName: "hand.raised.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange)
      }
    }
    .frame(width: 16)
  }

  /// Other live sessions as small chips; a tap follows that one.
  private var switcher: some View {
    HStack(spacing: 6) {
      ForEach(others, id: \.id) { item in
        Button { onSelect(item.id) } label: {
          HStack(spacing: 5) {
            AgentMascot(tool: item.tool, size: 13)
            Text(item.title ?? item.project ?? item.tool.shortName).font(.system(size: 11, weight: .medium)).lineLimit(1)
            Circle().fill(item.needsAttention ? Color.orange : item.isWorking ? AgentBrand.color(item.tool) : .green)
              .frame(width: 5, height: 5)
          }
          .foregroundStyle(IslandInk.secondary)
          .padding(.horizontal, 9).frame(height: 24)
          .background(IslandFill.subtle, in: Capsule())
          .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.95))
        .help(L10n.tr("Follow this session"))
      }
      Spacer(minLength: 0)
    }
  }
}

/// The right-hand card: what is being written, what runs, or that the agent is done.
struct AgentFileCardView: View {
  let card: AgentFileCard?
  let session: CodingAgentSession
  let tint: Color

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.055))
      content.padding(.horizontal, 16)
    }
    .animation(.spring(duration: 0.35, bounce: 0.1), value: card)
  }

  @ViewBuilder private var content: some View {
    switch card {
    case .writing(let file, let added, let removed):
      fileBlock(file: file, added: added, removed: removed, caption: L10n.tr("Saving…"), busy: true)
    case .saved(let file, let added, let removed):
      fileBlock(file: file, added: added, removed: removed, caption: L10n.tr("Saved"), busy: false)
    case .running(let command):
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "apple.terminal.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
          // A raw command reads as code; the agent's own description of it reads as a sentence.
          let sentence = command.first?.isUppercase == true
          Text(command).font(.system(size: sentence ? 13 : 14, weight: sentence ? .semibold : .bold, design: sentence ? .default : .monospaced))
            .foregroundStyle(IslandInk.primary).lineLimit(sentence ? 2 : 1).truncationMode(.tail)
        }
        AgentBusyBar(tint: tint)
      }
    case .attention(let what):
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: "hand.raised.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
          Text(Self.attentionTitle(what)).font(.system(size: 13, weight: .semibold)).foregroundStyle(IslandInk.primary)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        Button(L10n.tr("Open")) { CodingAgentLocator.open(session) }
          .buttonStyle(IslandPillStyle(prominent: true, tint: .orange))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    case .done:
      HStack(spacing: 8) {
        Image(systemName: "checkmark.seal.fill").font(.system(size: 17)).foregroundStyle(.white, .green)
        Text("Done").font(.system(size: 14, weight: .semibold)).foregroundStyle(IslandInk.primary)
      }
    case nil:
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
          Text(L10n.tr("Thinking…")).font(.system(size: 13, weight: .semibold)).foregroundStyle(IslandInk.secondary)
        }
        AgentBusyBar(tint: tint)
      }
    }
  }

  /// "Approve: Running swift build" → "Approve: Run swift build", in the app's language.
  static func attentionTitle(_ what: String) -> String {
    let prefix = "Approve: "
    guard what.hasPrefix(prefix) else { return CodingAgentParser.localized(what) }
    return L10n.tr("Approve: %@", AgentStepList.localized(String(what.dropFirst(prefix.count))))
  }

  private func fileBlock(file: String, added: Int?, removed: Int?, caption: String, busy: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 7) {
        Image(systemName: "doc.text.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
        Text(file).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(tint)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 4)
        if let added, let removed, added + removed > 0 {
          HStack(spacing: 6) {
            if added > 0 { Text("+\(added)").foregroundStyle(Color.green.opacity(0.9)) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Color.red.opacity(0.85)) }
          }
          .font(.system(size: 13, weight: .semibold, design: .monospaced))
          .contentTransition(.numericText())
        }
      }
      Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(IslandInk.secondary)
      if busy { AgentBusyBar(tint: tint) } else {
        Capsule().fill(tint.opacity(0.9)).frame(height: 3)
      }
    }
  }
}

/// An indeterminate bar: something is in flight, with no invented percentage.
struct AgentBusyBar: View {
  let tint: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(tint.opacity(0.22))
        if reduceMotion {
          Capsule().fill(tint.opacity(0.6))
        } else {
          TimelineView(.animation) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            let width = proxy.size.width * 0.35
            Capsule().fill(tint).frame(width: width)
              .offset(x: -width + (proxy.size.width + width) * phase)
          }
        }
      }
      .clipShape(Capsule())
    }
    .frame(height: 3)
    .accessibilityLabel(L10n.tr("In progress"))
  }
}
