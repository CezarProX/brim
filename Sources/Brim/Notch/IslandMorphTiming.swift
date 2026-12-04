import CoreGraphics
import Foundation

/// Timing for what still rides SwiftUI's springs: the closed island's row swapping owner (a window
/// on the transaction's progress) and the bubbles' split and merge (`IslandBubbleSlot`). The shell,
/// its glass and the open content are the transition engine's (`IslandStage`, `IslandTimeline`).
/// Windows were read off the reference films; see docs/ISLAND-MOTION-REFERENCE.md.
enum IslandMorphTiming {
  /// Incoming content: hidden while the shell travels, blurring in over its last ~13%.
  static let arrival: ClosedRange<CGFloat> = 0.86...0.99
  /// Outgoing content: gone in the spring's first two or three frames, before the shell has moved much.
  static let departure: ClosedRange<CGFloat> = 0.8...1.0
  static let maxBlur: CGFloat = 8
  static let hiddenScale: CGFloat = 0.96

  /// A merging bubble (its transition running 1 -> 0) is under the island once progress drops to here.
  static let merge: ClosedRange<CGFloat> = 0.42...1.0
  /// A splitting bubble (0 -> 1) stays tucked under the island's edge until progress reaches here.
  static let split: ClosedRange<CGFloat> = 0.38...1.0
  /// How far out (0 under the island, 1 at rest) a bubble is when its bridge starts to thin.
  static let pinch: CGFloat = 0.7

  /// Where `progress` is inside `window`, 0...1. Spring overshoot past the window stays 1.
  static func phase(_ progress: CGFloat, _ window: ClosedRange<CGFloat>) -> CGFloat {
    let span = window.upperBound - window.lowerBound
    guard span > 0 else { return progress >= window.upperBound ? 1 : 0 }
    return min(1, max(0, (progress - window.lowerBound) / span))
  }

  /// `phase` eased with smoothstep, for opacity and blur.
  static func ramp(_ progress: CGFloat, _ window: ClosedRange<CGFloat>) -> CGFloat {
    let x = phase(progress, window)
    return x * x * (3 - 2 * x)
  }

  struct Reveal: Equatable {
    var opacity: CGFloat
    var blur: CGFloat
    var scale: CGFloat
  }

  /// How content looks at transition `progress` (0 hidden, 1 shown) for its window.
  static func reveal(_ progress: CGFloat, window: ClosedRange<CGFloat>) -> Reveal {
    let shown = ramp(progress, window)
    return Reveal(opacity: shown, blur: (1 - shown) * maxBlur, scale: hiddenScale + (1 - hiddenScale) * shown)
  }

  /// Seconds until a spring(response:dampingFraction:) step first reaches `fraction` of its travel,
  /// or nil if it never does within two seconds.
  static func time(toReach fraction: CGFloat, response: Double, damping: Double) -> Double? {
    let w = 2 * Double.pi / response
    func value(_ t: Double) -> Double {
      guard damping < 1 else { return 1 - exp(-w * t) * (1 + w * t) }
      let wd = w * (1 - damping * damping).squareRoot()
      return 1 - exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t))
    }
    var t = 0.0
    while t <= 2 {
      if value(t) >= Double(fraction) { return t }
      t += 0.0005
    }
    return nil
  }

  /// A bubble's glyph: it vanishes the moment a merge starts, and rides out whole on a split.
  static func bubbleGlyphOpacity(_ progress: CGFloat, merging: Bool) -> CGFloat {
    merging ? ramp(progress, 0.9...0.98) : 1
  }

  /// The bridge drawn across the gap while a bubble meets or leaves the island: half-heights at its
  /// ends and at its middle (smaller, so it reads as a neck).
  struct Neck: Equatable {
    var end: CGFloat
    var middle: CGFloat
  }

  /// The neck for a bubble `out` of the way from under the island (0) to rest (1), with `gap` points
  /// of daylight between them now. Full while the bubble is mostly joined, thinning from `pinch` and
  /// gone just before rest. Nil at rest, past the pinch-off, and while the two overlap (they touch).
  static func neck(out: CGFloat, gap: CGFloat, diameter: CGFloat) -> Neck? {
    guard gap > 0, diameter > 0 else { return nil }
    let joined = 1 - ramp(out, pinch...0.95)
    guard joined > 0 else { return nil }
    let radius = diameter / 2
    return Neck(end: radius * 0.8 * joined, middle: radius * 0.55 * joined * joined)
  }
}

/// What the open island is showing, as one identity: a change swaps the content through the morph
/// handoff (old blurs out, new blurs in) on the transaction that resizes the shell.
struct MorphContentKey: Hashable {
  let page: IslandPage
  /// The activity card Home draws instead of the widget shelf; nil for the shelf and other pages.
  let activity: IslandActivity?
  /// The widget open on the Widgets page (nil for its grid and other pages).
  var widget: IslandWidgetTile? = nil

  /// The card Home draws for `selected` when it is not showing the shelf (mirrors `homePage`):
  /// the song has no card there, and a timer only while one runs.
  static func homeCard(_ selected: IslandActivity?, timerRunning: Bool) -> IslandActivity? {
    switch selected {
    case .none, .music?: nil
    case .timer?: timerRunning ? .timer : nil
    case let other?: other
    }
  }
}
