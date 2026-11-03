// AsyncDeadline.swift
// Brim
//
// Races an async request against a deadline. Unlike a task group, it returns at the deadline even
// when the request ignores cancellation (a ScreenCaptureKit call that never answers), so the
// caller's state machine can recover instead of waiting forever.

import Foundation

enum AsyncDeadline {
    struct TimedOut: Error {}

    static func run<T>(seconds: Double, _ operation: @escaping () async throws -> T) async throws -> T {
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            let work = Task {
                do {
                    let value = try await operation()
                    if once.claim() { continuation.resume(returning: value) }
                } catch {
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                guard once.claim() else { return }
                work.cancel()
                continuation.resume(throwing: TimedOut())
            }
        }
    }

    /// The first caller to claim it wins; the continuation is resumed exactly once.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.withLock {
                guard !claimed else { return false }
                claimed = true
                return true
            }
        }
    }
}
