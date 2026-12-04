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
  /// False when the slot holds no bubble: the disc that hides a merging glyph must not draw alone.
  var coversGlyph = true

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
      .overlay(Circle().fill(.black).opacity(coversGlyph ? 1 - IslandMorphTiming.bubbleGlyphOpacity(progress, merging: merging) : 0))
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

/// One side's bubble slot, always mounted. A bubble arriving pinches off the island; one leaving
/// merges back under it; one changing hands does both, the merge finishing before the split starts.
/// Both run on one keyframe clock per change (the shell's open spring), evaluated every frame.
/// Driven through insert/remove transitions instead, the bubble's content was tweened between the
/// end states while only the drawing added inside the modifier followed the windows, and a bubble
/// inserted or removed in the same update as its state never played its animation at all.
struct IslandBubbleSlot<Bubble: View>: View {
  /// What this side shows now; nil when it has no bubble (or the open card swallowed it).
  let activity: IslandActivity?
  let side: IslandBubbleSide
  let travel: CGFloat
  let bridge: IslandBubbleBridge?
  /// The spring a change plays on; nil (Reduce Motion) cuts over.
  let spring: NotchMotion.Spring?
  var speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale
  @ViewBuilder let bubble: (IslandActivity) -> Bubble

  @State private var leaving: IslandActivity?
  /// What the slot draws: `activity`, one run-loop turn behind on a change, so a new bubble first
  /// appears with its keyframes already running (tucked under the island) instead of at rest.
  @State private var displayed: IslandActivity?
  @State private var change = 0

  /// Long enough for the spring to settle; the leaving bubble is dropped after it.
  private var duration: Double { 0.7 * speedScale }

  var body: some View {
    ZStack {
      // Never empty: a keyframe animator over empty content is not running when the bubble and the
      // trigger arrive in the same update, and the merge never played.
      ZStack {
        Color.clear
        if let leaving { bubble(leaving).id(leaving).transition(.identity) }
      }
      .keyframeAnimator(initialValue: CGFloat(1), trigger: change) { content, value in
        content.modifier(IslandBubbleSplit(progress: 1 - value, side: side, travel: travel, merging: true, bridge: bridge,
                                           coversGlyph: leaving != nil))
      } keyframes: { _ in keyframes }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      ZStack {
        Color.clear
        // Its own identity per activity, swapped without a transition: otherwise the old glyph's
        // content cross-faded into the new one over the whole spring, leaving the bubble see-through.
        if let displayed { bubble(displayed).id(displayed).transition(.identity) }
      }
      .keyframeAnimator(initialValue: CGFloat(1), trigger: change) { content, value in
        content.modifier(IslandBubbleSplit(progress: value, side: side, travel: travel, bridge: bridge))
      } keyframes: { _ in keyframes }
    }
    .onChange(of: activity, initial: true) { old, new in
      guard spring != nil, old != new else {
        leaving = nil
        displayed = new
        return
      }
      leaving = old
      change += 1
      let id = change
      Task { @MainActor in
        guard id == change else { return }
        displayed = new
        try? await Task.sleep(for: .seconds(duration))
        if id == change { leaving = nil }
      }
    }
  }

  @KeyframesBuilder<CGFloat> private var keyframes: some Keyframes<CGFloat> {
    let shell = spring ?? NotchMotion.Spring.open
    MoveKeyframe(0)
    SpringKeyframe(1, duration: duration,
                   spring: SwiftUI.Spring(response: shell.response * speedScale, dampingRatio: shell.damping))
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
