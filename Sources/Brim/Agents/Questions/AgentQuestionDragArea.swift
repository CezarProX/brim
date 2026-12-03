import AppKit
import SwiftUI

/// The question card's background: dragging it moves the popup. Done by hand instead of with
/// `isMovableByWindowBackground`, so a press on the card is handled by Brim and the buttons and reply field
/// above it keep their clicks.
struct AgentQuestionDragArea: NSViewRepresentable {
  func makeNSView(context: Context) -> DragView { DragView() }
  func updateNSView(_ view: DragView, context: Context) {}

  final class DragView: NSView {
    private var grab: (pointer: CGPoint, origin: CGPoint)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      grab = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
    }

    override func mouseDragged(with event: NSEvent) {
      guard let window, let grab else { return }
      let pointer = window.convertPoint(toScreen: event.locationInWindow)
      window.setFrameOrigin(CGPoint(x: grab.origin.x + pointer.x - grab.pointer.x, y: grab.origin.y + pointer.y - grab.pointer.y))
    }

    override func mouseUp(with event: NSEvent) { grab = nil }
  }
}
