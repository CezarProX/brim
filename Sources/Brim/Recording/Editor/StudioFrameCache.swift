// StudioFrameCache.swift
// Brim
//
// Decoded source frames for the paused preview, so a style tweak redraws without decoding again.
// Bounded by bytes, not by count: one 2400 px frame is 13-15 MB, so a count of 90 held more than
// a gigabyte after a long scrub.

import CoreGraphics

struct StudioFrameCache {
    /// About ten full-size frames.
    static let defaultBudget = 160 * 1024 * 1024

    let budget: Int
    private var frames: [Int: CGImage] = [:]
    /// Least recently used first.
    private var order: [Int] = []
    private(set) var bytes = 0

    init(budget: Int = defaultBudget) {
        self.budget = max(0, budget)
    }

    var count: Int { frames.count }

    /// The frame for `key`, marking it as recently used.
    mutating func frame(for key: Int) -> CGImage? {
        guard let frame = frames[key] else { return nil }
        touch(key)
        return frame
    }

    mutating func insert(_ frame: CGImage, for key: Int) {
        if let old = frames[key] { bytes -= Self.size(of: old) }
        frames[key] = frame
        bytes += Self.size(of: frame)
        touch(key)
        // The newest frame always stays, even when it alone is over budget.
        while bytes > budget, order.count > 1, let oldest = order.first {
            order.removeFirst()
            if let evicted = frames.removeValue(forKey: oldest) { bytes -= Self.size(of: evicted) }
        }
    }

    mutating func removeAll() {
        frames.removeAll()
        order.removeAll()
        bytes = 0
    }

    private mutating func touch(_ key: Int) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    static func size(of frame: CGImage) -> Int { frame.bytesPerRow * frame.height }
}
