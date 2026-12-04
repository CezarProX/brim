import CoreGraphics
import Foundation

/// Timing for the island's content handoffs, read off the reference films. Pure SwiftUI content
/// (the closed island's rows, activity cards, page changes) is a window on the progress of the
/// transaction that moves the shell, so shape and content cannot drift and the speed preset scales
/// both. Two things are timed from those springs instead: the open card's reveal
/// (`IslandContentReveal.swift`, for AppKit-hosted content) and a bubble swap (`IslandBubbleSlot`,
/// on the layout spring).
/// Windows were read off the reference films; see docs/ISLAND-MOTION-REFERENCE.md.
enum IslandMorphTiming {
  /// Incoming content: hidden while the shell travels, blurring in over its last ~13%.
  static let arrival: ClosedRange<CGFloat> = 0.86...0.99
  /// Outgoing content: gone in the spring's first two or three frames, before the shell has moved much.
  static let departure: ClosedRange<CGFloat> = 0.8...1.0
  static let maxBlur: CGFloat = 8
  /// The open card's content blurring in once mounted: the reference takes about three frames.
  static let arrivalFade: Double = 0.08
  /// The open card's content blurring out as a close starts, in seconds, eased out: mostly gone by
  /// ~35% of the close spring's travel and fully by ~55%, so there is something to follow while the
  /// shell starts to move.
  static let departureFade: Double = 0.12
  /// Compact content (and the bubbles) as a close lands: soft from 70% of the close spring's travel,
  /// sharp by 97%, so the end does not pop.
  static let compactArrival: ClosedRange<CGFloat> = 0.7...0.97
  /// How much of the shell spring the black over the glass takes: it thins out over the open's first
  /// 45%, so the tint arrives with the growth rather than on the still-small island before it grows,
  /// and closes over the glass in the close's last 45%, so the island stays glass while it shrinks.
  static let glassShows: ClosedRange<CGFloat> = 0...0.45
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

  /// When the open card mounts its content: the open spring reaching the arrival window, scaled by
  /// the speed preset. Content hosted in AppKit (scroll views) takes its opacity from the
  /// transaction it was inserted in, not frame by frame, so it is inserted then rather than windowed.
  static func arrivalDelay(speedScale: Double) -> Double {
    let open = NotchMotion.Spring.open
    return (time(toReach: arrival.lowerBound, response: open.response, damping: open.damping) ?? 0) * speedScale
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

/// A page change inside the open island (another page, an opened widget and back, Home's card) as
/// one crossfade started with the switch, while the shell resizes on the page spring: the old page
/// blurs and fades out over `outgoing`, the new one blurs in from `incomingDelay`, overlapping, so the
/// card is never empty. 1.1.1 hid the old page at once and revealed the new one from a timer once the
/// resize was mostly done: on the real screen an empty card of the new size for 125–190 ms.
enum IslandPageCrossfade {
  /// The old page, eased in (it holds early, then goes), in seconds.
  static let outgoing: Double = 0.12
  /// The new page starts this long after the switch...
  static let incomingDelay: Double = 0.03
  /// ...and is sharp this long after that, eased out.
  static let incoming: Double = 0.18

  static func outgoingOpacity(_ t: Double) -> Double { 1 - easeIn(t / outgoing) }
  static func incomingOpacity(_ t: Double) -> Double { easeOut((t - incomingDelay) / incoming) }

  /// SwiftUI's `.easeIn` / `.easeOut`: cubic Béziers (0.42, 0, 1, 1) and (0, 0, 0.58, 1).
  static func easeIn(_ x: Double) -> Double { bezier(x, 0.42, 0, 1, 1) }
  static func easeOut(_ x: Double) -> Double { bezier(x, 0, 0, 0.58, 1) }

  private static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
    guard x > 0 else { return 0 }
    guard x < 1 else { return 1 }
    func curve(_ s: Double, _ a: Double, _ b: Double) -> Double {
      3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
    }
    var lo = 0.0, hi = 1.0
    for _ in 0..<40 {
      let mid = (lo + hi) / 2
      if curve(mid, x1, x2) < x { lo = mid } else { hi = mid }
    }
    return curve((lo + hi) / 2, y1, y2)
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
