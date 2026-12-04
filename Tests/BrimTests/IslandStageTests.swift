import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import Brim

/// The transition engine's pure parts: its spring, its timeline and its model (targets, retargeting,
/// what stays mounted). Every island change runs through these, so the invariants are checked over
/// whole progress ranges and every ordered page pair, not at a few points.
struct IslandSpringMotionTests {
  /// SwiftUI's spring(response:dampingFraction:) step response from rest.
  private func swiftUIStep(_ t: Double, response: Double, damping: Double) -> Double {
    let w = 2 * Double.pi / response
    let wd = w * (1 - damping * damping).squareRoot()
    return 1 - exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t))
  }

  @Test(arguments: [(0.38, 0.77), (0.44, 0.86), (0.42, 0.85)])
  func fromRestItIsSwiftUIsSpring(spring: (Double, Double)) {
    let motion = IslandSpringMotion(response: spring.0, damping: spring.1)
    for ms in stride(from: 0, through: 800, by: 4) {
      let t = Double(ms) / 1000
      #expect(abs(motion.value(t) - swiftUIStep(t, response: spring.0, damping: spring.1)) < 1e-9)
    }
  }

  @Test(arguments: [0.6, 0.85, 1.0, 1.4])
  func velocityIsTheDerivativeAndStartsAtTheGivenSpeed(damping: Double) {
    let motion = IslandSpringMotion(response: 0.42, damping: damping, initialVelocity: 3.5)
    #expect(abs(motion.velocity(0) - 3.5) < 1e-9)
    #expect(abs((motion.value(0.0001) - motion.value(0)) / 0.0001 - 3.5) < 0.01)
    for ms in stride(from: 10, through: 600, by: 10) {
      let t = Double(ms) / 1000, h = 1e-6
      let numeric = (motion.value(t + h) - motion.value(t - h)) / (2 * h)
      #expect(abs(numeric - motion.velocity(t)) < 1e-3)
    }
    #expect(motion.isSettled(2))
  }
}

struct IslandTimelineTests {
  /// The page change's crossfade: the windows overlap and old + new never leave the card emptier
  /// than half, across the whole progress range (overshoot included).
  @Test func pageCrossfadeIsNeverEmpty() {
    let windows = IslandTimeline.windows(.page)
    #expect(windows.incoming.lowerBound < windows.outgoing.upperBound, "the windows overlap")
    for k in 0...1200 {
      let p = Double(k) / 1000
      let sum = IslandTimeline.leaving(p, .page) + IslandTimeline.arriving(p, .page)
      #expect(sum >= 0.5, "card nearly empty at progress \(p)")
    }
  }

  @Test(arguments: [IslandTransitionKind.open, .close, .page])
  func curvesAreMonotonicAndEndAtRest(kind: IslandTransitionKind) {
    var lastOut = 1.0, lastIn = 0.0
    for k in 0...1000 {
      let p = Double(k) / 1000
      let out = IslandTimeline.leaving(p, kind), arriving = IslandTimeline.arriving(p, kind)
      #expect(out <= lastOut + 1e-12 && arriving >= lastIn - 1e-12)
      lastOut = out
      lastIn = arriving
    }
    #expect(IslandTimeline.leaving(0, kind) == 1 && IslandTimeline.arriving(0, kind) == 0)
    #expect(IslandTimeline.leaving(1, kind) == 0 && IslandTimeline.arriving(1, kind) == 1)
  }

  /// On the page spring the new page starts within ~50 ms of the switch and is sharp by ~0.22 s.
  @Test func pageTimingOnThePageSpring() throws {
    let spring = NotchMotion.Spring.pageResize
    let windows = IslandTimeline.windows(.page)
    let start = try #require(IslandMorphTiming.time(toReach: CGFloat(windows.incoming.lowerBound),
                                                    response: spring.response, damping: spring.damping))
    let sharp = try #require(IslandMorphTiming.time(toReach: CGFloat(windows.incoming.upperBound),
                                                    response: spring.response, damping: spring.damping))
    #expect(start <= 0.05)
    #expect(sharp <= 0.22)
  }

  @Test func blackOverGlassAndChromeFollowOpenness() {
    #expect(IslandTimeline.blackOverGlass(openness: 0) == 1)
    #expect(IslandTimeline.blackOverGlass(openness: 0.45) == 0)
    #expect(IslandTimeline.openChrome(openness: 0.8) == 0)
    #expect(IslandTimeline.openChrome(openness: 1) == 1)
  }
}

struct IslandStageModelTests {
  private let closed = IslandOutline(size: CGSize(width: 180, height: 37), expansion: 0, offsetX: 6)
  private func open(_ width: CGFloat, _ height: CGFloat) -> IslandOutline {
    IslandOutline(size: CGSize(width: width, height: height), expansion: 1)
  }
  private func layout(_ width: CGFloat, _ height: CGFloat) -> IslandSlotLayout {
    IslandSlotLayout(natural: CGSize(width: width, height: height), scale: 1,
                     size: CGSize(width: width, height: height), insets: EdgeInsets())
  }
  private func page(_ page: IslandPage, widget: IslandWidgetTile? = nil) -> IslandSlot {
    .page(MorphContentKey(page: page, activity: nil, widget: widget))
  }
  private func openTarget(_ slot: IslandSlot, _ width: CGFloat, _ height: CGFloat) -> IslandStageTarget {
    IslandStageTarget(open: true, slot: slot, outline: open(width, height), layout: layout(width, height))
  }

  /// The pages in the tab bar and a widget, with distinct sizes.
  private var pages: [(IslandSlot, CGFloat, CGFloat)] {
    [(page(.home), 560, 200), (page(.clipboard), 620, 300), (page(.music), 420, 180),
     (page(.widgets), 620, 260), (page(.tray), 600, 240), (page(.widgets, widget: .agents), 620, 330)]
  }

  /// Every ordered pair of pages, both directions alike: from the first frame the old page and the
  /// new one are both mounted, the card is never empty, the old page stays mounted (live) until it has
  /// faded, the new one starts within ~50 ms and is sharp by ~0.22 s, and the outline travels on the
  /// page spring from the old size to the new without a jump.
  @Test func everyPagePairCrossfadesTheSameWayInBothDirections() {
    for (a, aw, ah) in pages {
      for (b, bw, bh) in pages where a != b {
        var model = IslandStageModel()
        model.retarget(openTarget(a, aw, ah), at: 0, animated: false)
        model.retarget(openTarget(b, bw, bh), at: 10, animated: true)
        let first = model.frame(at: 10)!
        #expect(first.outline.size == CGSize(width: aw, height: ah), "starts at the old size")
        #expect(Set(model.mountedSlots(at: 10)) == [a, b])
        var newStarted: Double?, newSharp: Double?, oldGone: Double?
        var lastWidth = Double(aw)
        for ms in 0...600 {
          let t = 10 + Double(ms) / 1000
          let frame = model.frame(at: t)!
          let old = frame.opacity[a] ?? 0, new = frame.opacity[b] ?? 0
          #expect(old + new >= 0.5, "\(a) → \(b) nearly empty at \(ms) ms")
          if old > 0.0005 { #expect(model.mountedSlots(at: t).contains(a), "old page torn down mid-fade") }
          if newStarted == nil, new > 0.02 { newStarted = Double(ms) }
          if newSharp == nil, new > 0.99 { newSharp = Double(ms) }
          if oldGone == nil, old < 0.0005 { oldGone = Double(ms) }
          let width = Double(frame.outline.size.width)
          #expect(abs(width - lastWidth) < abs(Double(bw - aw)) * 0.12 + 0.5, "no jump in width at \(ms) ms")
          lastWidth = width
        }
        #expect((newStarted ?? 999) <= 50, "\(a) → \(b): new page late")
        #expect((newSharp ?? 999) <= 230, "\(a) → \(b): new page sharp late")
        #expect((oldGone ?? 999) <= 150, "\(a) → \(b): old page lingers")
        #expect(model.isSettled(at: 11))
      }
    }
  }

  /// A new target mid-transition starts from what is on screen: outline, opacities and the
  /// outline's velocity are continuous at the retarget, and the page that was arriving becomes one
  /// that leaves from where it was.
  @Test func retargetIsContinuous() {
    var model = IslandStageModel()
    let home = page(.home), clipboard = page(.clipboard), music = page(.music)
    model.retarget(openTarget(home, 560, 200), at: 0, animated: false)
    model.retarget(openTarget(clipboard, 620, 300), at: 1, animated: true)
    let t = 1.07
    let before = model.frame(at: t)!
    let h = 0.0005
    let widthSpeedBefore = (model.frame(at: t)!.outline.size.width - model.frame(at: t - h)!.outline.size.width) / h
    model.retarget(openTarget(music, 420, 180), at: t, animated: true)
    let after = model.frame(at: t)!
    #expect(abs(after.outline.size.width - before.outline.size.width) < 0.01)
    #expect(abs(after.outline.size.height - before.outline.size.height) < 0.01)
    #expect(abs((after.opacity[home] ?? 0) - (before.opacity[home] ?? 0)) < 1e-6)
    #expect(abs((after.opacity[clipboard] ?? 0) - (before.opacity[clipboard] ?? 0)) < 1e-6)
    #expect((after.opacity[music] ?? 0) == 0)
    let widthSpeedAfter = (model.frame(at: t + h)!.outline.size.width - after.outline.size.width) / h
    #expect(abs(widthSpeedAfter - widthSpeedBefore) < abs(widthSpeedBefore) * 0.05 + 20,
            "velocity carried: \(widthSpeedBefore) → \(widthSpeedAfter)")
    #expect(Set(model.mountedSlots(at: t)) == [home, clipboard, music])
    // Rapid clicks: never empty while the targets change every 40 ms.
    var clock = t
    for slot in [home, clipboard, music, home, clipboard] {
      for ms in stride(from: 0, to: 40, by: 2) {
        let frame = model.frame(at: clock + Double(ms) / 1000)!
        #expect(frame.opacity.values.reduce(0, +) >= 0.35, "empty during rapid switching")
      }
      clock += 0.04
      model.retarget(openTarget(slot, 600, 250), at: clock, animated: true)
    }
  }

  /// Close mid-open and reopen mid-close are continuous too, and the content that was showing fades
  /// from where it was.
  @Test func openAndCloseRetargetContinuously() {
    var model = IslandStageModel()
    let home = page(.home)
    let closedTarget = IslandStageTarget(open: false, slot: .compact, outline: closed)
    model.retarget(closedTarget, at: 0, animated: false)
    model.retarget(openTarget(home, 560, 200), at: 1, animated: true)
    #expect(model.transition?.kind == .open)
    let mid = model.frame(at: 1.12)!
    model.retarget(closedTarget, at: 1.12, animated: true)
    #expect(model.transition?.kind == .close)
    let after = model.frame(at: 1.12)!
    #expect(abs(after.outline.size.width - mid.outline.size.width) < 0.01)
    #expect(abs(after.openness - mid.openness) < 1e-9)
    model.retarget(openTarget(home, 560, 200), at: 1.2, animated: true)
    #expect(model.transition?.kind == .open)
    for ms in 0...700 {
      let frame = model.frame(at: 1.2 + Double(ms) / 1000)!
      #expect(frame.outline.size.width > 0 && frame.outline.size.height > 0)
    }
    #expect(model.isSettled(at: 2.5))
  }

  /// The approved open and close: open lands on the open spring, the close is the single retract,
  /// content arrives at the end of the open and leaves at the start of the close.
  @Test func openAndCloseKeepTheApprovedFeel() {
    var model = IslandStageModel()
    let home = page(.home)
    let closedTarget = IslandStageTarget(open: false, slot: .compact, outline: closed)
    model.retarget(closedTarget, at: 0, animated: false)
    model.retarget(openTarget(home, 560, 200), at: 1, animated: true)
    #expect(model.transition?.motion.response == NotchMotion.Spring.open.response)
    #expect((model.frame(at: 1.1)!.opacity[home] ?? 0) == 0, "the shell grows empty")
    #expect((model.frame(at: 1.3)!.opacity[home] ?? 0) > 0.95)
    model.settle(at: 3)
    model.retarget(closedTarget, at: 3, animated: true)
    #expect(model.transition?.motion.response == NotchMotion.Spring.close.response)
    #expect(model.transition?.motion.damping == NotchMotion.Spring.close.damping)
    #expect((model.frame(at: 3.05)!.opacity[home] ?? 0) < 0.6, "content leaving in the first frames")
    #expect((model.frame(at: 3.05)!.opacity[home] ?? 0) > 0, "not cut on frame 1")
    var minWidth = CGFloat.infinity
    for ms in 0...600 { minWidth = min(minWidth, model.frame(at: 3 + Double(ms) / 1000)!.outline.size.width) }
    #expect(minWidth > closed.size.width * 0.98, "no dip below the compact island")
  }

  @Test func reduceMotionHasNoOvershoot() {
    var model = IslandStageModel()
    model.reduceMotion = true
    model.retarget(openTarget(page(.home), 560, 200), at: 0, animated: false)
    model.retarget(openTarget(page(.clipboard), 620, 300), at: 1, animated: true)
    for ms in 0...800 { #expect(model.frame(at: 1 + Double(ms) / 1000)!.outline.size.height <= 300.001) }
  }
}

/// The engine object: with no display link to tick it (an offscreen render, a test), every change
/// lands at once, so what is drawn is the settled state, never a transition frozen at its start.
@MainActor
struct IslandStageEngineTests {
  @Test func withoutADisplayLinkEveryChangeLandsAtOnce() {
    let stage = IslandStage()
    let closed = IslandStageTarget(open: false, slot: .compact,
                                   outline: IslandOutline(size: CGSize(width: 180, height: 37), expansion: 0))
    let home = IslandStageTarget(
      open: true, slot: .page(MorphContentKey(page: .home, activity: nil)),
      outline: IslandOutline(size: CGSize(width: 560, height: 200), expansion: 1),
      layout: IslandSlotLayout(natural: CGSize(width: 560, height: 200), scale: 1,
                               size: CGSize(width: 560, height: 200), insets: EdgeInsets()))
    stage.transition(to: closed, animated: true)
    stage.transition(to: home, animated: true)
    #expect(stage.clock.frame == .resting(home))
    #expect(stage.slots == [home.slot])
    stage.transition(to: closed, animated: true)
    #expect(stage.clock.frame == .resting(closed))
    stage.settle()
    #expect(stage.clock.frame == .resting(closed))
  }
}

/// The pages and the stage carry no animation of their own for these changes: the engine alone
/// fades, blurs and moves them.
struct IslandStageSourceTests {
  private func source(_ relative: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
  }

  private func body(of function: String, in text: String) throws -> Substring {
    let start = try #require(text.range(of: function))
    var depth = 0
    var index = try #require(text[start.upperBound...].firstIndex(of: "{"))
    let open = index
    repeat {
      if text[index] == "{" { depth += 1 }
      if text[index] == "}" { depth -= 1 }
      index = text.index(after: index)
    } while depth > 0
    return text[open..<index]
  }

  @Test func pageContentHasNoTransitionsOrAnimations() throws {
    let pages = try source("Sources/Brim/Notch/NotchShelfView+Pages.swift")
    let view = try source("Sources/Brim/Notch/NotchShelfView.swift")
    let bodies = [try body(of: "func pageContent(for key: MorphContentKey)", in: pages),
                  try body(of: "func homePage(card: IslandActivity?)", in: pages),
                  try body(of: "private func openContent(_ slot: IslandSlot)", in: view)]
    for text in bodies {
      for forbidden in [".transition(", ".animation(", ".delay(", "onAppear"] {
        #expect(!text.contains(forbidden), "\(forbidden) in a page builder")
      }
    }
  }

  @Test func theEngineDrivesWithoutSwiftUIAnimations() throws {
    for file in ["IslandStage.swift", "IslandStageViews.swift", "IslandStageModel.swift", "IslandTimeline.swift"] {
      let text = try source("Sources/Brim/Notch/Transition/\(file)")
      #expect(!text.contains("withAnimation"), "\(file)")
      #expect(!text.contains(".animation("), "\(file)")
      #expect(!text.replacingOccurrences(of: ".transition(.identity)", with: "").contains(".transition("), "\(file)")
    }
  }
}
