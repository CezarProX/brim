import CoreGraphics
import Foundation
import Testing

@testable import Brim

/// The island's content handoff and bubble split/merge are windows on the shell spring's own
/// progress, so they cannot drift from the shape. Values come from the Droppy reference films
/// (docs/ISLAND-MOTION-REFERENCE.md).
struct IslandMorphTimingTests {
  /// A SwiftUI spring(response:dampingFraction:) step response, to place frames on the curve.
  private func spring(_ t: Double, response: Double, damping: Double) -> CGFloat {
    let w = 2 * Double.pi / response
    guard damping < 1 else { return CGFloat(1 - exp(-w * t) * (1 + w * t)) }
    let wd = w * (1 - damping * damping).squareRoot()
    return CGFloat(1 - exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t)))
  }

  @Test func phaseAndRampClampTheWindow() {
    #expect(IslandMorphTiming.phase(0.2, 0.4...0.8) == 0)
    #expect(abs(IslandMorphTiming.phase(0.6, 0.4...0.8) - 0.5) < 1e-9)
    #expect(IslandMorphTiming.phase(1.04, 0.4...0.8) == 1, "spring overshoot stays at 1")
    #expect(abs(IslandMorphTiming.ramp(0.6, 0.4...0.8) - 0.5) < 1e-9)
    #expect(IslandMorphTiming.ramp(0.45, 0.4...0.8) < 0.125, "smoothstep starts slower than linear")
  }

  @Test func revealIsInvisibleAndBlurredAtZeroSharpAtOne() {
    let hidden = IslandMorphTiming.reveal(0, window: IslandMorphTiming.arrival)
    #expect(hidden.opacity == 0)
    #expect(hidden.blur == IslandMorphTiming.maxBlur)
    #expect(hidden.scale < 1)
    let shown = IslandMorphTiming.reveal(1, window: IslandMorphTiming.arrival)
    #expect(shown.opacity == 1 && shown.blur == 0 && shown.scale == 1)
  }

  /// Opening: the reference's content shows at ~40% on its frame 10, ~80% on 11, solid by 12, with
  /// the shell past 90% of its travel. Its shell starts a frame after the spring's t = 0, so on
  /// Brim's open spring that is frames 11 to 13.
  @Test func incomingContentArrivesAtTheEndOfTheOpen() {
    let open = NotchMotion.Spring.open
    func opacity(_ frame: Int) -> CGFloat {
      IslandMorphTiming.reveal(spring(Double(frame) / 60, response: open.response, damping: open.damping),
                               window: IslandMorphTiming.arrival).opacity
    }
    #expect(opacity(9) < 0.05, "nothing while the shell is still small")
    #expect(opacity(11) > 0.2 && opacity(11) < 0.75)
    #expect(opacity(13) > 0.9)
  }

  /// Closing: the reference's open content is ~30% on the first frame and gone on the second.
  @Test func outgoingContentLeavesInTheFirstFrames() {
    let close = NotchMotion.Spring.close
    func opacity(_ frame: Int) -> CGFloat {
      // Removal runs the transition from identity (1) to active (0).
      IslandMorphTiming.reveal(1 - spring(Double(frame) / 60, response: close.response, damping: close.damping),
                               window: IslandMorphTiming.departure).opacity
    }
    #expect(opacity(2) < 0.5)
    #expect(opacity(3) == 0)
  }

  /// Open content hosted in AppKit (scroll views) cannot be windowed frame by frame, so the open card
  /// mounts its content when the open spring reaches the arrival window: ~frame 10 at 60 Hz.
  @Test func contentMountsWhenTheOpenSpringReachesTheWindow() throws {
    let open = NotchMotion.Spring.open
    let t = try #require(IslandMorphTiming.time(toReach: IslandMorphTiming.arrival.lowerBound, response: open.response,
                                   damping: open.damping))
    #expect(abs(spring(t, response: open.response, damping: open.damping) - IslandMorphTiming.arrival.lowerBound) < 0.01)
    #expect(t > 9.0 / 60 && t < 11.0 / 60)
    #expect(IslandMorphTiming.arrivalDelay(speedScale: 2) == 2 * IslandMorphTiming.arrivalDelay(speedScale: 1))
    #expect(IslandMorphTiming.time(toReach: 2, response: 0.4, damping: 1) == nil, "never reached")
  }

  /// The island's glass: little frost at mid clarity (the reference's clear, tinted look), none at
  /// full clarity, never more than half frost at zero; monotonic, clamped.
  @Test func shellGlassFrostFallsOffWithClarity() {
    #expect(DynamicGlassShellBackdrop.shellClarity(1) == 1)
    #expect(DynamicGlassShellBackdrop.shellClarity(0) == 0.5)
    #expect(DynamicGlassShellBackdrop.shellClarity(0.5) == 0.875)
    #expect(DynamicGlassShellBackdrop.shellClarity(-1) == 0.5 && DynamicGlassShellBackdrop.shellClarity(2) == 1)
    #expect(DynamicGlassShellBackdrop.shellClarity(0.3) < DynamicGlassShellBackdrop.shellClarity(0.6))
  }

  @Test func springsMatchTheMeasuredReference() {
    #expect(NotchMotion.Spring.open == NotchMotion.Spring(response: 0.38, damping: 0.77))
    #expect(NotchMotion.Spring.close == NotchMotion.Spring(response: 0.34, damping: 0.8))
  }

  /// A merging bubble loses its glyph at once and is under the island by mid-spring; a splitting one
  /// only starts once the merge is done, so a swap reads as absorb, then pinch off.
  @Test func swapMergesBeforeItSplits() {
    let merge = IslandMorphTiming.merge
    let split = IslandMorphTiming.split
    #expect(merge.lowerBound >= split.lowerBound - 0.1)
    // Removal progress p falls 1 -> 0; insertion rises 0 -> 1 on the same spring s: p_in = s, p_out = 1 - s.
    for s in stride(from: CGFloat(0), through: 1, by: 0.05) {
      let leaving = IslandMorphTiming.phase(1 - s, merge)
      let arriving = IslandMorphTiming.phase(s, split)
      #expect(!(leaving > 0.5 && arriving > 0.5), "both bubbles half out at s \(s)")
    }
    #expect(IslandMorphTiming.bubbleGlyphOpacity(0.85, merging: true) == 0, "the glyph leaves first")
    #expect(IslandMorphTiming.bubbleGlyphOpacity(0.2, merging: false) == 1, "it rides out with the bubble")
  }

  /// The gooey bridge, by how far out the bubble is (0 under the island, 1 at rest): none at rest,
  /// full while the bubble is mostly joined, thinning to a pinch-off just before it settles (the
  /// reference shows it for 3-4 frames). Never wider than the bubble, thinner in the middle than at
  /// its ends (a neck, not a bar), and none while the bubble overlaps the island.
  @Test func neckPinchesOffBeforeTheBubbleRests() throws {
    let diameter: CGFloat = 32
    let gap: CGFloat = 4
    #expect(IslandMorphTiming.neck(out: 1, gap: gap, diameter: diameter) == nil)
    #expect(IslandMorphTiming.neck(out: 0.97, gap: gap, diameter: diameter) == nil)
    #expect(IslandMorphTiming.neck(out: 0.5, gap: -2, diameter: diameter) == nil, "overlapping")
    let joined = try #require(IslandMorphTiming.neck(out: 0.5, gap: gap, diameter: diameter))
    let pinching = try #require(IslandMorphTiming.neck(out: 0.88, gap: gap, diameter: diameter))
    #expect(joined.end <= diameter / 2 && joined.end > pinching.end)
    #expect(joined.middle < joined.end && pinching.middle < pinching.end)
  }
}
