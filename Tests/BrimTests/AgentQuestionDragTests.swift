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
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    host.layoutSubtreeIfNeeded()
    return panel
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

    static func replyField(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2 - 40, y: inset + 16)
    }

    static func lastOption(in panel: NSWindow) -> CGPoint {
      CGPoint(x: panel.frame.width / 2, y: inset + 34 + 12 + 17)
    }
  }

  @Test func dragOnTheCardMovesThePanel() async throws {
    let panel = try await makePanel(log: Log())
    defer { panel.orderOut(nil) }
    let start = panel.frame.origin
    // Grab the card in its header, between the agent's name and the buttons, then move 60 right and 40 down.
    let grab = Layout.header(in: panel)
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
