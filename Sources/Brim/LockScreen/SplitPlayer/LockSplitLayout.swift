import CoreGraphics
import Foundation

/// Where the pieces of the fullscreen split player go. Pure, so the proportions are tested and the
/// view only places what this returns. All frames are in the scene's own space, origin top-left.
struct LockSplitLayout: Equatable {
    /// The artwork takes this share of the width.
    static let artworkShare: CGFloat = 0.55
    /// The active lyric line sits this far down the column: the upper third.
    static let lyricsAnchor: CGFloat = 0.30

    let size: CGSize
    let artwork: CGRect
    /// Title, scrubber, transport and volume, inset from the artwork's edges.
    let controls: CGRect
    /// The output-device button, bottom-left over the gradient.
    let outputButton: CGRect
    let lyrics: CGRect
    /// Time and date, top-right.
    let clock: CGRect
    /// The lyrics | queue switch, bottom-right.
    let toggle: CGRect
    /// The big clock behind the subject, in artwork space.
    let depthClock: CGRect

    init(size: CGSize) {
        let width = max(size.width, 1), height = max(size.height, 1)
        self.size = CGSize(width: width, height: height)
        let artWidth = (width * Self.artworkShare).rounded()
        artwork = CGRect(x: 0, y: 0, width: artWidth, height: height)

        let inset = min(64, max(20, artWidth * 0.1))
        let bottom = min(40, max(16, height * 0.04))
        let button: CGFloat = 40
        outputButton = CGRect(x: inset, y: height - bottom - button, width: button, height: button)
        let controlsHeight = min(height * 0.40, 300)
        controls = CGRect(x: inset, y: height - bottom - button - 14 - controlsHeight,
                          width: artWidth - inset * 2, height: controlsHeight)

        let margin = min(56, max(20, width * 0.035))
        let rightEdge = width - margin
        clock = CGRect(x: rightEdge - 260, y: margin * 0.7, width: 260, height: 34)
        let pillWidth: CGFloat = 92, pillHeight: CGFloat = 34
        toggle = CGRect(x: rightEdge - pillWidth, y: height - bottom - pillHeight, width: pillWidth, height: pillHeight)

        let lyricsX = artWidth + min(48, width * 0.03)
        let lyricsTop = clock.maxY + 10
        lyrics = CGRect(x: lyricsX, y: lyricsTop, width: max(0, rightEdge - lyricsX),
                        height: max(0, toggle.minY - 12 - lyricsTop))

        let clockHeight = min(artWidth * 0.34, height * 0.3)
        // Inside the part of the cover that is not faded into the right column, with room for the drift.
        depthClock = CGRect(x: artWidth * 0.05, y: height * 0.12, width: artWidth * 0.72, height: clockHeight)
    }

    /// Whether `frame` stays inside the scene.
    func contains(_ frame: CGRect) -> Bool {
        CGRect(origin: .zero, size: size).contains(frame)
    }
}

/// What the right-hand column shows.
enum LockSplitPanel: Equatable {
    case lyrics, queue, output

    /// Falls back when the asked-for panel has nothing behind it: the queue panel needs a queue,
    /// and lyrics that never arrived make way for the queue when there is one.
    static func resolve(_ requested: LockSplitPanel, hasQueue: Bool, hasLyrics: Bool) -> LockSplitPanel {
        switch requested {
        case .output: return .output
        case .queue: return hasQueue ? .queue : .lyrics
        case .lyrics: return hasLyrics || !hasQueue ? .lyrics : .queue
        }
    }

    /// The lyrics | queue switch is shown only when there is a queue to switch to.
    static func showsToggle(hasQueue: Bool) -> Bool { hasQueue }
}

/// Which pictures the left side stacks, decided once so the view stays plain.
struct LockSplitLayers: Equatable {
    var video: Bool
    var drift: Bool
    var depthClock: Bool

    /// A playing video moves by itself and a still cut-out would not follow it, so Clock Depth only
    /// runs over the still cover; the Ken Burns drift is the fallback motion.
    static func plan(motionArt: Bool, hasVideo: Bool, clockDepth: Bool, hasMask: Bool, clockVisibility: Double = 1,
                     reduceMotion: Bool) -> LockSplitLayers {
        let video = motionArt && hasVideo && !reduceMotion
        return LockSplitLayers(video: video, drift: motionArt && !video && !reduceMotion,
                               depthClock: clockDepth && hasMask && !video
                                   && ClockDepthPolicy.clockStaysVisible(clockVisibility))
    }
}

/// Lyrics column choices that are pure: where the active line goes and how it is lit.
enum LockLyricsScroll {
    enum Highlight: Equatable { case words, line }

    /// Word by word only when the lyrics source ships word timing; otherwise the whole line lights.
    static func highlight(for lyrics: TimedLyrics) -> Highlight { lyrics.hasWordTiming ? .words : .line }

    /// The fractional row the column centres on: the active line, or the first one before it starts.
    static func position(lyrics: TimedLyrics, time: TimeInterval, lookahead: TimeInterval = 0.12) -> Double {
        Double(lyrics.index(at: time, lookahead: lookahead) ?? 0)
    }
}
