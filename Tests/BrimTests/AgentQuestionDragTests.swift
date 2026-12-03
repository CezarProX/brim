import AppKit
import SwiftUI
import Testing

@testable import Brim

/// The question popup in its real panel, driven with synthesized mouse events: a drag on the card moves the
/// panel, and the option buttons and the reply field still take their clicks.
@MainActor
@Suite(.serialized)
struct AgentQuestionDragTests {
  final class Log {
    var chosen: [[String]] = []
    var replies: [String] = []
  }

  private func request() -> AgentQuestionRequest {
    let object: [String: Any] = [
      "agent": "claude", "cwd": "/Users/me/screenshot app", "sessionId": "s",
      "question": "The release build is green. How do you want to ship it?",
      "options": [["label": "Ship it now"], ["label": "Wait until Monday"]],
    ]
    return try! AgentQuestionRequest.parse(try! JSONSerialization.data(withJSONObject: object))
  }

  private func makePanel(log: Log) async throws -> AgentQuestionPanel {
    let card = AgentQuestionCardView(request: request(), onChoose: { log.chosen.append($0) }, onReply: { log.replies.append($0) })
    let host = AgentQuestionPanelController.host(for: card)
    let panel = AgentQuestionPanel(frame: CGRect(origin: CGPoint(x: 300, y: 300), size: host.fittingSize))
    panel.contentView = host
    panel.orderFrontRegardless()
    // Wait for SwiftUI to lay the card out and put its drag area in place; under a loaded test run a fixed
    // sleep was not always enough.
    for _ in 0..<60 {
      host.layoutSubtreeIfNeeded()
      if let area = Self.dragArea(in: host), area.bounds.width > 300 { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    try await Task.sleep(for: .milliseconds(300))
    return panel
  }

  private static func dragArea(in view: NSView) -> NSView? {
    if view is AgentQuestionDragArea.DragView { return view }
    return view.subviews.lazy.compactMap { dragArea(in: $0) }.first
  }

  private func send(_ type: NSEvent.EventType, _ panel: NSWindow, at location: CGPoint) throws {
    let event = try #require(NSEvent.mouseEvent(
      with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    panel.sendEvent(event)
  }

  private func click(_ panel: NSWindow, atScreen point: CGPoint) async throws {
    let location = CGPoint(x: point.x - panel.frame.minX, y: point.y - panel.frame.minY)
    try send(.leftMouseDown, panel, at: location)
    try await Task.sleep(for: .milliseconds(40))
    try send(.leftMouseUp, panel, at: location)
    try await Task.sleep(for: .milliseconds(250))
  }

  /// Points on the card in window coordinates (bottom-left origin). SwiftUI exposes no accessibility tree in a
  /// test process, so they come from the card's fixed metrics: 12 pt panel margin, 16 pt card padding, a
  /// 26 pt header, a ~34 pt reply field at the bottom and ~34 pt option rows 6 pt apart above it.
  enum Layout {
    static let inset: CGFloat = 12 + 16

    static func header(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2 + 40, y: panel.frame.height - inset - 13)
    }

    /// The question text: below the 26 pt header and its 12 pt gap.
    static func question(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2 - 60, y: panel.frame.height - inset - 26 - 12 - 9)
    }

    static func replyField(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2 - 40, y: inset + 16)
    }

    static func lastOption(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2, y: inset + 34 + 12 + 17)
    }
  }

  @Test(arguments: ["header", "question"])
  func dragOnTheCardMovesThePanel(spot: String) async throws {
    let panel = try await makePanel(log: Log())
    defer { panel.orderOut(nil) }
    var moves = 0
    let watch = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: nil) { _ in moves += 1 }
    defer { NotificationCenter.default.removeObserver(watch) }
    let start = panel.frame.origin
    // Grab the card in its header (between the name and the buttons) or on the question text, move 60 right, 40 down.
    let grab = spot == "header" ? Layout.header(in: panel) : Layout.question(in: panel)
    try send(.leftMouseDown, panel, at: grab)
    for step in 1...3 {
      // Window coordinates follow the panel as it moves, so each step is relative to where it is now.
      let moved = CGPoint(x: Double(step) * 20, y: -Double(step) * 40 / 3)
      let screen = CGPoint(x: start.x + grab.x + moved.x, y: start.y + grab.y + moved.y)
      try send(.leftMouseDragged, panel, at: CGPoint(x: screen.x - panel.frame.minX, y: screen.y - panel.frame.minY))
      try await Task.sleep(for: .milliseconds(30))
    }
    let end = CGPoint(x: start.x + grab.x + 60 - panel.frame.minX, y: start.y + grab.y - 40 - panel.frame.minY)
    try send(.leftMouseUp, panel, at: end)
    try await Task.sleep(for: .milliseconds(100))
    #expect(abs(panel.frame.minX - (start.x + 60)) < 1.5, "moved to \(panel.frame.origin) from \(start)")
    #expect(abs(panel.frame.minY - (start.y - 40)) < 1.5, "moved to \(panel.frame.origin) from \(start)")
    // The controller remembers the spot from this notification, as the anchor below.
    #expect(moves >= 1)
    let anchor = AgentQuestionPlacement.anchor(of: panel.frame)
    #expect(anchor == CGPoint(x: start.x + 60 + panel.frame.width / 2, y: start.y - 40 + panel.frame.height))
    let settings = DropletRender.isolatedSettings()
    settings.agentQuestionAnchor = anchor
    #expect(settings.agentQuestionAnchor == anchor)
  }

  @Test func optionButtonsStillTakeClicks() async throws {
    let log = Log()
    let panel = try await makePanel(log: log)
    defer { panel.orderOut(nil) }
    let before = panel.frame.origin
    let option = Layout.lastOption(in: panel)
    try await click(panel, atScreen: CGPoint(x: panel.frame.minX + option.x, y: panel.frame.minY + option.y))
    #expect(log.chosen == [["Wait until Monday"]])
    #expect(panel.frame.origin == before, "a click must not move the panel")
  }

  @Test func replyFieldTakesFocusOnClick() async throws {
    let panel = try await makePanel(log: Log())
    defer { panel.orderOut(nil) }
    let field = Layout.replyField(in: panel)
    try await click(panel, atScreen: CGPoint(x: panel.frame.minX + field.x, y: panel.frame.minY + field.y))
    #expect(panel.firstResponder is NSTextView || panel.firstResponder is NSTextField, "first responder: \(String(describing: panel.firstResponder))")
  }
}
