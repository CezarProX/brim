import AppKit
import Combine
import SwiftUI

/// A borderless panel under the notch that shows the head of the question queue. Separate from the
/// island's own shell so it never competes with the shelf; it takes keyboard focus only when the
/// reply field is clicked.
final class AgentQuestionPanel: NSPanel {
  init(frame: CGRect) {
    super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    hidesOnDeactivate = false
    // The card's own drag area moves it (`AgentQuestionDragArea`); AppKit's background drag stays off so a
    // press is never claimed by both.
    isMovable = true
    isMovableByWindowBackground = false
    isReleasedWhenClosed = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class AgentQuestionPanelController {
  static let shared = AgentQuestionPanelController()
  private var panel: AgentQuestionPanel?
  private var host: NSHostingView<AnyView>?
  private var shownID: UUID?
  private var watch: AnyCancellable?
  private var moveWatch: NSObjectProtocol?
  private var placing = false
  private let coordinator = AgentQuestionCoordinator.shared

  func start() {
    guard watch == nil else { return }
    watch = coordinator.$queue.receive(on: RunLoop.main).sink { [weak self] queue in self?.sync(queue) }
  }

  private func sync(_ queue: AgentQuestionQueue) {
    guard let entry = queue.current else {
      shownID = nil
      panel?.orderOut(nil)
      return
    }
    guard entry.id != shownID else { return }
    shownID = entry.id
    let view = AgentQuestionCardView(
      request: entry.request, waiting: queue.waiting,
      onChoose: { [coordinator] in coordinator.choose($0) }, onReply: { [coordinator] in coordinator.reply($0) },
      onDecide: { [coordinator] in coordinator.decide(allow: $0) },
      onJump: { [coordinator] in coordinator.jumpToTerminal() }, onClose: { [coordinator] in coordinator.dismiss() })
    let hosting = Self.host(for: view)
    let size = hosting.fittingSize
    let panel = self.panel ?? AgentQuestionPanel(frame: CGRect(origin: .zero, size: size))
    self.panel = panel
    panel.contentView = hosting
    host = hosting
    watchMoves(of: panel)
    placing = true
    panel.setFrame(frame(for: size), display: true)
    placing = false
    panel.orderFrontRegardless()
  }

  /// The card as the panel hosts it, with the margin its shadow needs.
  static func host(for card: AgentQuestionCardView) -> NSHostingView<AnyView> {
    NSHostingView(rootView: AnyView(card.padding(12)))
  }

  /// Remembers where the user dragged the popup, so the next question opens in the same place.
  private func watchMoves(of panel: AgentQuestionPanel) {
    guard moveWatch == nil else { return }
    moveWatch = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, !self.placing, let frame = self.panel?.frame else { return }
        AppSettings.shared.agentQuestionAnchor = AgentQuestionPlacement.anchor(of: frame)
      }
    }
  }

  /// Under the camera housing until the user drags it; then wherever they left it, kept on a screen.
  private func frame(for size: CGSize) -> CGRect {
    let anchor = AppSettings.shared.agentQuestionAnchor
    if let anchor, let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(anchor) }) {
      return AgentQuestionPlacement.frame(size: size, screen: screen.visibleFrame, safeTop: 0, anchor: anchor)
    }
    let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    let top = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : 24
    return AgentQuestionPlacement.frame(size: size, screen: screen.frame, safeTop: top, anchor: nil)
  }
}
