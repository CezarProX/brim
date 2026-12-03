import SwiftUI

/// What a bubble needs to draw the gooey bridge to the closed island while it splits or merges.
struct IslandBubbleBridge: Equatable {
  /// The gap between island and bubble at rest (`NotchGeometry.bubbleGap`).
  var restGap: CGFloat
  /// Radius of the island's rounded end on the bubble's side; 0 for the notch's straight side.
  var islandCap: CGFloat
}

/// A bubble pinching off the island's side, or merging back into it, like the reference films: it
/// slides out from under the island's edge joined to it by a neck that thins and snaps, then settles
/// at its gap. Merging, its glyph goes at once, then it slides back under the island.
/// `progress` is 1 at rest and 0 fully under the island; Animatable, so it is evaluated every frame.
struct IslandBubbleSplit: ViewModifier, Animatable {
  var progress: CGFloat
  let side: IslandBubbleSide
  /// How far the bubble travels out from the island (its own width plus the gap).
  let travel: CGFloat
  var merging = false
  /// Nil draws no bridge (the open card, whose glass a black neck would cut across).
  var bridge: IslandBubbleBridge?

  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  func body(content: Content) -> some View {
    let out = IslandMorphTiming.phase(progress, merging ? IslandMorphTiming.merge : IslandMorphTiming.split)
    let direction: CGFloat = side == .trailing ? 1 : -1
    let shift = travel * (1 - out)
    let scale = 0.6 + 0.4 * out
    // One fixed structure for every value of progress (no branches on it).
    content
      // The glyph leaves before a merge moves: a black disc over it, the bubble's own colour.
      .overlay(Circle().fill(.black).opacity(1 - IslandMorphTiming.bubbleGlyphOpacity(progress, merging: merging)))
      .scaleEffect(scale, anchor: side == .trailing ? .leading : .trailing)
      .offset(x: -direction * shift)
      // No opacity here: the bubble sits behind the shell, which hides it when tucked under. Opacity
      // on content with a Canvas or TimelineView (the waveform, the timer ring) is handed to Core
      // Animation as one tween over the whole spring, so a fade left emerging bubbles see-through.
      .background(
        IslandBubbleNeck(out: out, shift: shift, scale: scale, bridge: bridge, mirrored: side == .leading)
          .fill(.black)
          .allowsHitTesting(false))
  }
}

/// The bridge between island and bubble: a band whose top and bottom curve in toward the middle.
/// Drawn in the bubble's resting frame; empty at rest, past the pinch-off, or without a bridge.
struct IslandBubbleNeck: Shape {
  /// How far out of the island the bubble is: 0 under it, 1 at rest.
  var out: CGFloat
  /// How far the bubble is pulled in toward the island.
  var shift: CGFloat
  var scale: CGFloat
  var bridge: IslandBubbleBridge?
  /// A leading bubble: the island is on its right.
  var mirrored: Bool

  /// How far into a round end of `radius` the band must reach to be `halfHeight` tall there.
  static func inset(radius: CGFloat, halfHeight: CGFloat) -> CGFloat {
    guard radius > halfHeight else { return 0 }
    return radius - (radius * radius - halfHeight * halfHeight).squareRoot()
  }

  func path(in rect: CGRect) -> Path {
    guard let bridge else { return Path() }
    let diameter = rect.height * scale
    guard let neck = IslandMorphTiming.neck(out: out, gap: bridge.restGap - shift, diameter: diameter)
    else { return Path() }
    // As a trailing bubble: island edge at -restGap, the bubble's near edge pulled in by `shift`.
    // Each end tucks into its rounded shape far enough to be as tall as the neck there.
    let from = -bridge.restGap - Self.inset(radius: bridge.islandCap, halfHeight: neck.end)
    let to = -shift + Self.inset(radius: diameter / 2, halfHeight: neck.end)
    let mid = (from + to) / 2
    let centerY = rect.midY
    // A quadratic's midpoint is half its end plus half its control: this control puts the curve's
    // middle `neck.middle` from the centre line.
    let control = 2 * neck.middle - neck.end
    var path = Path()
    path.move(to: CGPoint(x: from, y: centerY - neck.end))
    path.addQuadCurve(to: CGPoint(x: to, y: centerY - neck.end), control: CGPoint(x: mid, y: centerY - control))
    path.addLine(to: CGPoint(x: to, y: centerY + neck.end))
    path.addQuadCurve(to: CGPoint(x: from, y: centerY + neck.end), control: CGPoint(x: mid, y: centerY + control))
    path.closeSubpath()
    guard mirrored else { return path }
    return path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
  }
}

/// One side's bubble slot. When its activity changes hands, the old bubble merges into the island
/// and the new one pinches off it on one spring, the merge finishing before the split starts.
/// The slot stays mounted and drives `IslandBubbleSplit` with a value it animates itself: driven
/// through an insert/remove transition instead, the bubble's content was tweened between the two
/// end states while only the drawing added inside the modifier followed the windows.
struct IslandBubbleSlot<Bubble: View>: View {
  let activity: IslandActivity
  let side: IslandBubbleSide
  let travel: CGFloat
  let bridge: IslandBubbleBridge?
  let animation: Animation?
  @ViewBuilder let bubble: (IslandActivity) -> Bubble

  @State private var leaving: IslandActivity?
  /// 0 when a swap starts, 1 once the new bubble rests.
  @State private var swap: CGFloat = 1
  @State private var swapID = 0

  var body: some View {
    ZStack {
      if let leaving {
        bubble(leaving)
          .id(leaving)
          .transition(.identity)
          .modifier(IslandBubbleSplit(progress: 1 - swap, side: side, travel: travel, merging: true, bridge: bridge))
          .allowsHitTesting(false)
          .accessibilityHidden(true)
          .transition(.identity)
      }
      // Its own identity per activity, swapped without a transition: otherwise the old glyph's
      // content cross-faded into the new one over the whole spring, leaving the bubble see-through.
      bubble(activity)
        .id(activity)
        .transition(.identity)
        .modifier(IslandBubbleSplit(progress: swap, side: side, travel: travel, bridge: bridge))
    }
    .onChange(of: activity) { old, _ in
      guard let animation else {
        leaving = nil
        return
      }
      swapID += 1
      let id = swapID
      leaving = old
      swap = 0
      // Next turn of the run loop, so the start state is on screen before the spring runs from it.
      Task { @MainActor in
        guard id == swapID else { return }
        withAnimation(animation, completionCriteria: .logicallyComplete) { swap = 1 } completion: {
          if id == swapID { leaving = nil }
        }
      }
    }
  }
}

extension AnyTransition {
  /// A bubble arriving or leaving outright (no activity in its slot before or after).
  static func islandBubble(_ side: IslandBubbleSide, travel: CGFloat, reduceMotion: Bool,
                           bridge: IslandBubbleBridge? = nil) -> AnyTransition {
    if reduceMotion { return .opacity }
    return .asymmetric(
      insertion: .modifier(active: IslandBubbleSplit(progress: 0, side: side, travel: travel, bridge: bridge),
                           identity: IslandBubbleSplit(progress: 1, side: side, travel: travel, bridge: bridge)),
      removal: .modifier(
        active: IslandBubbleSplit(progress: 0, side: side, travel: travel, merging: true, bridge: bridge),
        identity: IslandBubbleSplit(progress: 1, side: side, travel: travel, merging: true, bridge: bridge)))
  }
}
