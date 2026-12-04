import AppKit

/// Shows a window for a test without putting it over whatever the person at the Mac is doing: it sits
/// just above the desktop, behind every app window, and never takes focus. Events sent to it directly
/// and pictures taken of it by window number work the same as for a window in front.
@MainActor
enum TestWindows {
  static func show(_ window: NSWindow) {
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    window.collectionBehavior.formUnion([.stationary, .ignoresCycle])
    window.orderFrontRegardless()
  }
}
