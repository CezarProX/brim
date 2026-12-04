import CoreGraphics
import Foundation
import Testing

@testable import Brim

/// The island's content handoff and bubble split/merge are windows on the shell spring's own
/// progress, so they cannot drift from the shape. Values come from the reference films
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

  /// Closing: the open content blurs out over about the close's first third (not gone on frame 1,
  /// not lingering past half the travel), and the compact content arrives over its last third.
  @Test func closeContentHandoffSpansTheRetract() throws {
    let close = NotchMotion.Spring.retract
    let third = try #require(IslandMorphTiming.time(toReach: 0.25, response: close.response, damping: close.damping))
    let most = try #require(IslandMorphTiming.time(toReach: 0.6, response: close.response, damping: close.damping))
    #expect(IslandMorphTiming.departureFade >= third && IslandMorphTiming.departureFade <= most)
    #expect(IslandMorphTiming.departureFade > 2.0 / 60, "visible over several frames")
    func compact(_ t: Double) -> CGFloat {
      IslandMorphTiming.reveal(spring(t, response: close.response, damping: close.damping),
                               window: IslandMorphTiming.compactArrival).opacity
    }
    let landing = try #require(IslandMorphTiming.time(toReach: 0.7, response: close.response, damping: close.damping))
    #expect(compact(landing - 0.01) == 0, "nothing while the shell is still wide")
    let near = try #require(IslandMorphTiming.time(toReach: 0.97, response: close.response, damping: close.damping))
    #expect(compact(near) > 0.99, "sharp before the shell lands")
  }

  /// The retract is one spring from open to compact: velocity continuous from the first frame to
  /// rest, no frame moving more than a quarter of the travel at 120 Hz (40% at 60 Hz, the owner's
  /// bound for "visible as motion"), an undershoot past compact of under 1%, settled in 0.3–0.5 s.
  @Test func retractIsOneVisibleMotion() {
    let close = NotchMotion.Spring.retract
    let values = (0...120).map { spring(Double($0) / 120, response: close.response, damping: close.damping) }
    let steps = zip(values, values.dropFirst()).map { $1 - $0 }
    #expect(steps.max()! < 0.25)
    let steps60 = stride(from: 0, to: 118, by: 2).map { values[$0 + 2] - values[$0] }
    #expect(steps60.max()! < 0.4)
    // Continuous velocity: one spring, so frame-to-frame changes of the step stay small (no stop
    // and restart, which the 1.1.1 bare-pill regrow had at its join).
    let jerk = zip(steps, steps.dropFirst()).map { abs($1 - $0) }
    #expect(jerk.max()! < 0.03)
    let movingFrames = steps.filter { $0 > 0.002 }.count
    #expect(movingFrames >= 24, "travel spread over at least 0.2 s of 120 Hz frames")
    #expect(values.max()! < 1.01, "undershoot past compact under 1%")
    let settled = values.firstIndex { abs($0 - 1) < 0.01 }!
    #expect(settled >= 36 && settled <= 60, "within 1% of compact between 0.3 and 0.5 s")
  }

  /// A page change is one crossfade: the windows overlap, the card is never empty (old + new opacity
  /// never below 0.5), the new page starts by 0.06 s and is sharp by ~0.22 s, the old is gone by 0.12 s.
  @Test func pageCrossfadeNeverLeavesTheCardEmpty() {
    typealias Plan = IslandPageCrossfade
    #expect(Plan.incomingDelay < Plan.outgoing, "the windows overlap")
    #expect(Plan.incomingDelay <= 0.06)
    #expect(Plan.incomingDelay + Plan.incoming <= 0.22)
    #expect(Plan.outgoing >= 0.1 && Plan.outgoing <= 0.13)
    for ms in 0...300 {
      let t = Double(ms) / 1000
      #expect(Plan.outgoingOpacity(t) + Plan.incomingOpacity(t) >= 0.5, "card nearly empty at \(ms) ms")
    }
    #expect(Plan.outgoingOpacity(0) == 1 && Plan.incomingOpacity(0) == 0)
    #expect(Plan.outgoingOpacity(Plan.outgoing) < 0.001)
    #expect(Plan.incomingOpacity(Plan.incomingDelay + Plan.incoming) > 0.999)
    // The curves are SwiftUI's: easeOut is ahead of linear, easeIn behind.
    #expect(Plan.easeOut(0.5) > 0.65 && Plan.easeIn(0.5) < 0.35)
  }

  /// `defaults write … debugCloseResponse/Damping` override the built-in springs, within range only.
  @Test func debugDefaultsTuneTheSprings() throws {
    let defaults = try #require(UserDefaults(suiteName: "IslandMorphTimingTests.\(UUID().uuidString)"))
    #expect(NotchMotion.Spring.tuned(.retract, key: "Close", defaults: defaults) == .retract)
    defaults.set(0.5, forKey: "debugCloseResponse")
    defaults.set(0.9, forKey: "debugCloseDamping")
    #expect(NotchMotion.Spring.tuned(.retract, key: "Close", defaults: defaults)
            == NotchMotion.Spring(response: 0.5, damping: 0.9))
    defaults.set(0.6, forKey: "debugPageResponse")
    #expect(NotchMotion.Spring.tuned(.pageResize, key: "Page", defaults: defaults).response == 0.6)
    defaults.set(40.0, forKey: "debugOpenResponse")
    #expect(NotchMotion.Spring.tuned(.measuredOpen, key: "Open", defaults: defaults) == .measuredOpen,
            "out of range is ignored")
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

  /// Open is the reference's fit; the close was slowed from the fitted 0.34 / 0.80, which read as
  /// instant on a real 120 Hz screen.
  @Test func builtInSprings() {
    #expect(NotchMotion.Spring.measuredOpen == NotchMotion.Spring(response: 0.38, damping: 0.77))
    #expect(NotchMotion.Spring.retract == NotchMotion.Spring(response: 0.44, damping: 0.86))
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
