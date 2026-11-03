import Foundation

/// Stops one LAN address from raising the Accept/Decline alert again and again: after a
/// decline (or an alert nobody answered) that address waits `cooldown` seconds.
struct LocalSendPromptLimiter {
  var cooldown: TimeInterval = 30
  private var declinedAt: [String: Date] = [:]

  init(cooldown: TimeInterval = 30) { self.cooldown = cooldown }

  func allows(_ address: String, now: Date) -> Bool {
    guard let last = declinedAt[address] else { return true }
    return now.timeIntervalSince(last) >= cooldown
  }

  mutating func recordDecline(_ address: String, now: Date) {
    declinedAt = declinedAt.filter { now.timeIntervalSince($0.value) < cooldown }
    declinedAt[address] = now
  }
}

/// Caps how many connections the receive server serves at once, so a device on the same
/// network cannot pile up open sockets.
final class LocalSendConnectionGate: @unchecked Sendable {
  private let limit: Int
  private var active = 0
  private let lock = NSLock()

  init(limit: Int) { self.limit = limit }

  /// Takes a slot; false when the server is already full.
  func enter() -> Bool {
    lock.withLock {
      guard active < limit else { return false }
      active += 1
      return true
    }
  }

  func leave() { lock.withLock { active = max(0, active - 1) } }
}
