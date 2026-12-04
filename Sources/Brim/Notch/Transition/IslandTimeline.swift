import CoreGraphics
import Foundation

/// What kind of change a transition is; it picks the spring and the content windows.
enum IslandTransitionKind: Equatable {
  /// Closed → open.
  case open
  /// Open → closed.
  case close
  /// Open: another page, an opened widget and back, Home's card, a drop or notification card.
  case page
  /// The same content resizing (a Home edit, the HUD card, a compact island change).
  case resize
}

/// The pure timing of every island transition: one progress value from the kind's spring, and every
/// visible thing a function of it. Windows are fractions of the spring's progress.
enum IslandTimeline {
  /// Content blur at zero opacity, in points.
  static let maxBlur: CGFloat = 8
  /// Incoming content grows from this scale as it arrives.
  static let arrivingScale: CGFloat = 0.97

  /// The spring for a kind. Open and close are the ones the owner approved on the real screen.
  static func spring(_ kind: IslandTransitionKind, growing: Bool = true) -> NotchMotion.Spring {
    switch kind {
    case .open: NotchMotion.Spring.open
    case .close: NotchMotion.Spring.close
    case .page: NotchMotion.Spring.page
    case .resize: NotchMotion.Spring.page
    }
  }

  /// How the content that is leaving fades (1 → 0) and the content arriving shows (0 → 1).
  struct Windows: Equatable {
    var outgoing: ClosedRange<Double>
    var incoming: ClosedRange<Double>
  }

  static func windows(_ kind: IslandTransitionKind) -> Windows {
    switch kind {
    // The compact content blurs away in the open's first frames; the open card's content arrives
    // once the shell has nearly reached its size (the reference grows the shell empty).
    case .open: Windows(outgoing: 0...0.2, incoming: 0.86...0.99)
    // The open content blurs out over the close's first half while the shell is already moving;
    // the compact content blurs in over its last third, so the end does not pop.
    case .close: Windows(outgoing: 0...0.5, incoming: 0.7...0.97)
    // A crossfade: the old page holds early then goes, the new one rises from 15%, overlapping, so
    // the card is never empty.
    case .page: Windows(outgoing: 0...0.45, incoming: 0.15...0.75)
    case .resize: Windows(outgoing: 0...0.45, incoming: 0.15...0.75)
    }
  }

  /// Where `p` is inside `window`, 0...1.
  static func phase(_ p: Double, _ window: ClosedRange<Double>) -> Double {
    let span = window.upperBound - window.lowerBound
    guard span > 0 else { return p >= window.upperBound ? 1 : 0 }
    return min(1, max(0, (p - window.lowerBound) / span))
  }

  /// Leaving content's remaining share at progress `p`. On a page change it is eased in (it holds,
  /// then goes) so the card is never empty; on a close it is eased out, mostly gone in the first
  /// frames as the owner approved, so the shrinking shell is not a clipped slab of content.
  static func leaving(_ p: Double, _ kind: IslandTransitionKind) -> Double {
    let x = phase(p, windows(kind).outgoing)
    return kind == .close ? (1 - x) * (1 - x) : 1 - x * x
  }

  /// Arriving content's share at progress `p`: eased out (it rises quickly, then settles).
  static func arriving(_ p: Double, _ kind: IslandTransitionKind) -> Double {
    let x = phase(p, windows(kind).incoming)
    return 1 - (1 - x) * (1 - x)
  }

  /// The black over the glass at openness `o` (0 closed, 1 open): it thins over the first 45% of
  /// the way open and closes over the glass in the last 45% of the way shut.
  static func blackOverGlass(openness o: Double) -> Double {
    let x = phase(o, 0...0.45)
    return 1 - x * x * (3 - 2 * x)
  }

  /// The navigation capsule, the halo and the rim with the open card: in over the last of the open,
  /// out over the start of the close.
  static func openChrome(openness o: Double) -> Double {
    let x = phase(o, 0.86...0.99)
    return x * x * (3 - 2 * x)
  }

  /// A slot's look at opacity `o`.
  struct Look: Equatable {
    var opacity: Double
    var blur: CGFloat
    var scale: CGFloat
  }

  static func look(opacity o: Double, arriving: Bool) -> Look {
    let shown = min(1, max(0, o))
    let scale = arriving ? arrivingScale + (1 - arrivingScale) * CGFloat(shown) : 1
    return Look(opacity: shown, blur: CGFloat(1 - shown) * maxBlur, scale: scale)
  }
}
