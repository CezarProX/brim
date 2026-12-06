import CoreGraphics
import Foundation

/// What kind of change a transition is; it picks the spring and the choreography.
enum IslandTransitionKind: Equatable {
  /// Closed → open.
  case open
  /// Open → closed.
  case close
  /// Open: another page, an opened widget and back, Home's card, a drop or notification card.
  case page
  /// The same content resizing (a Home edit, the Agents hub's view switch, the HUD card).
  case resize
}

/// The timing of every island transition. The shell's outline rides a spring; the content does NOT:
/// each slot fades on its own clock, in seconds from the start of the change. Tied to the spring's
/// progress, the content used to be squeezed into the few frames where the spring moves fastest
/// (the open's content went from 0 to 100% in ~2 frames at the very end, a page change in ~4), which
/// read as content popping in. On its own clock it starts while the shell is still growing and takes
/// a quarter of a second, whatever the spring does.
enum IslandTimeline {
  /// A fade: starts `delay` seconds after the change, lasts `duration` (both before the speed preset).
  struct Envelope: Equatable {
    var delay: Double
    var duration: Double

    var end: Double { delay + duration }

    /// Where `elapsed` is inside the fade, 0...1.
    func phase(_ elapsed: Double, scale: Double = 1) -> Double {
      let span = duration * scale
      guard span > 0 else { return elapsed >= delay * scale ? 1 : 0 }
      return min(1, max(0, (elapsed - delay * scale) / span))
    }
  }

  /// One kind's choreography: the content leaving, the content arriving, the open chrome (tab bar,
  /// halo) and how the arriving content looks when it starts.
  struct Choreography: Equatable {
    var outgoing: Envelope
    var incoming: Envelope
    /// The open chrome: in over this on an open, out over it on a close.
    var chrome: Envelope
    /// The arriving content grows from this scale (anchored top-centre).
    var arrivingScale: CGFloat
    /// Blur at zero opacity, in points.
    var maxBlur: CGFloat
  }

  static func choreography(_ kind: IslandTransitionKind) -> Choreography {
    switch kind {
    // The compact row dissolves at once; the open content is there from the first tenth of a second,
    // growing with the shell from 94% and sharpening as the shell lands.
    case .open:
      Choreography(outgoing: Envelope(delay: 0, duration: 0.12), incoming: Envelope(delay: 0.06, duration: 0.28),
                   chrome: Envelope(delay: 0.16, duration: 0.2), arrivingScale: 0.94, maxBlur: 10)
    // The open content goes in the first ~130 ms so the shrinking shell never clips a slab of it;
    // the compact row comes back over the landing.
    case .close:
      Choreography(outgoing: Envelope(delay: 0, duration: 0.13), incoming: Envelope(delay: 0.2, duration: 0.2),
                   chrome: Envelope(delay: 0, duration: 0.08), arrivingScale: 1, maxBlur: 8)
    // A real crossfade: the old page holds a moment then goes, the new one rises over it from 60 ms,
    // so the card is never empty and never shows both at full strength for long.
    case .page:
      Choreography(outgoing: Envelope(delay: 0, duration: 0.17), incoming: Envelope(delay: 0.06, duration: 0.24),
                   chrome: Envelope(delay: 0, duration: 0), arrivingScale: 0.985, maxBlur: 6)
    case .resize:
      Choreography(outgoing: Envelope(delay: 0, duration: 0.17), incoming: Envelope(delay: 0.06, duration: 0.24),
                   chrome: Envelope(delay: 0, duration: 0), arrivingScale: 1, maxBlur: 6)
    }
  }

  /// The spring for a kind's outline.
  static func spring(_ kind: IslandTransitionKind) -> NotchMotion.Spring {
    switch kind {
    case .open: NotchMotion.Spring.open
    case .close: NotchMotion.Spring.close
    case .page, .resize: NotchMotion.Spring.page
    }
  }

  /// Leaving content's remaining share `elapsed` seconds in: eased in (it holds, then goes).
  static func leaving(_ elapsed: Double, _ kind: IslandTransitionKind, scale: Double = 1) -> Double {
    let x = choreography(kind).outgoing.phase(elapsed, scale: scale)
    return 1 - x * x
  }

  /// Arriving content's share `elapsed` seconds in: eased out (it rises quickly, then settles).
  static func arriving(_ elapsed: Double, _ kind: IslandTransitionKind, scale: Double = 1) -> Double {
    let x = choreography(kind).incoming.phase(elapsed, scale: scale)
    return 1 - (1 - x) * (1 - x) * (1 - x)
  }

  /// When everything of a kind's choreography has finished, in seconds.
  static func choreographyEnd(_ kind: IslandTransitionKind, scale: Double = 1) -> Double {
    let c = choreography(kind)
    return max(c.outgoing.end, c.incoming.end, c.chrome.end) * scale
  }

  /// The black over the glass at openness `o` (0 closed, 1 open): it thins over the first 45% of
  /// the way open and closes over the glass in the last 45% of the way shut.
  static func blackOverGlass(openness o: Double) -> Double {
    let x = min(1, max(0, o / 0.45))
    return 1 - x * x * (3 - 2 * x)
  }

  /// A slot's look at opacity `o`.
  struct Look: Equatable {
    var opacity: Double
    var blur: CGFloat
    var scale: CGFloat
  }

  static func look(opacity o: Double, arriving: Bool, arrivingScale: CGFloat = 1, maxBlur: CGFloat = 8) -> Look {
    let shown = min(1, max(0, o))
    let scale = arriving ? arrivingScale + (1 - arrivingScale) * CGFloat(shown) : 1
    // Nothing to blur once (nearly) sharp, and nothing to blur while hidden (the pages kept ready
    // sit at opacity 0 and would otherwise be re-blurred whenever their content ticks).
    let blur = shown > 0.995 || shown < 0.001 ? 0 : CGFloat(1 - shown) * maxBlur
    return Look(opacity: shown, blur: blur, scale: scale)
  }
}
