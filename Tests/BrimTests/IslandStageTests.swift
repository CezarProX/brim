import Combine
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
  /// The page change's crossfade: the fades overlap and old + new never leave the card emptier than
  /// half, at every millisecond, at every speed preset.
  @Test(arguments: [0.6, 1.0, 1.5])
  func pageCrossfadeIsNeverEmpty(scale: Double) {
    let c = IslandTimeline.choreography(.page)
    #expect(c.incoming.delay < c.outgoing.end, "the fades overlap")
    for ms in 0...600 {
      let t = Double(ms) / 1000
      let sum = IslandTimeline.leaving(t, .page, scale: scale) + IslandTimeline.arriving(t, .page, scale: scale)
      #expect(sum >= 0.5, "card nearly empty at \(ms) ms")
    }
  }

  @Test(arguments: [IslandTransitionKind.open, .close, .page])
  func curvesAreMonotonicAndEndAtRest(kind: IslandTransitionKind) {
    var lastOut = 1.0, lastIn = 0.0
    for ms in 0...800 {
      let t = Double(ms) / 1000
      let out = IslandTimeline.leaving(t, kind), arriving = IslandTimeline.arriving(t, kind)
      #expect(out <= lastOut + 1e-12 && arriving >= lastIn - 1e-12)
      lastOut = out
      lastIn = arriving
    }
    #expect(IslandTimeline.leaving(0, kind) == 1 && IslandTimeline.arriving(0, kind) == 0)
    #expect(IslandTimeline.leaving(1, kind) == 0 && IslandTimeline.arriving(1, kind) == 1)
  }

  /// The content never pops: at 120 Hz no frame changes an arriving slot's opacity by more than a
  /// fifth (on the spring-tied timeline the open's content went 0 → 100% in two frames).
  @Test(arguments: [IslandTransitionKind.open, .close, .page])
  func contentFadesOverManyFrames(kind: IslandTransitionKind) {
    var last = 0.0
    for frame in 0...120 {
      let value = IslandTimeline.arriving(Double(frame) / 120, kind)
      #expect(value - last <= 0.2, "\(kind) jumps at frame \(frame)")
      last = value
    }
  }

  @Test func blackOverGlassFollowsOpenness() {
    #expect(IslandTimeline.blackOverGlass(openness: 0) == 1)
    #expect(IslandTimeline.blackOverGlass(openness: 0.45) == 0)
  }

  @Test func aSharpSlotHasNoBlurFilter() {
    #expect(IslandTimeline.look(opacity: 1, arriving: true, arrivingScale: 0.94, maxBlur: 10).blur == 0)
    #expect(IslandTimeline.look(opacity: 0, arriving: false, maxBlur: 10).blur == 0, "hidden pages are not blurred")
    #expect(IslandTimeline.look(opacity: 0.5, arriving: false, maxBlur: 10).blur == 5)
    #expect(IslandTimeline.look(opacity: 0, arriving: true, arrivingScale: 0.94, maxBlur: 10).scale == 0.94)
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
  /// faded, the new one starts within ~80 ms and is sharp by ~0.32 s, and the outline travels on the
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
        #expect((newStarted ?? 999) <= 80, "\(a) → \(b): new page late")
        #expect((newSharp ?? 999) <= 320, "\(a) → \(b): new page sharp late")
        #expect((oldGone ?? 999) <= 180, "\(a) → \(b): old page lingers")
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

  /// The open is visibly a motion, not a jump: the shell takes over a fifth of a second to get 90% of
  /// the way, no 120 Hz frame moves it more than 6% of its travel, and the content grows in with it
  /// (there from ~0.1 s, sharp as it lands) instead of popping into an empty slab at the end. The close
  /// is one retract with the content gone early and never a dip below the compact island.
  @Test func openAndCloseAreVisibleMotions() {
    var model = IslandStageModel()
    let home = page(.home)
    let closedTarget = IslandStageTarget(open: false, slot: .compact, outline: closed)
    model.retarget(closedTarget, at: 0, animated: false)
    model.retarget(openTarget(home, 560, 200), at: 1, animated: true)
    #expect(model.transition?.motion.response == NotchMotion.Spring.open.response)
    var reached90: Double?, lastHeight = Double(closed.size.height), largestStep = 0.0
    let travel = 200 - Double(closed.size.height)
    for frame in 1...72 {
      let t = 1 + Double(frame) / 120
      let height = Double(model.frame(at: t)!.outline.size.height)
      largestStep = max(largestStep, abs(height - lastHeight) / travel)
      lastHeight = height
      if reached90 == nil, (height - Double(closed.size.height)) / travel >= 0.9 { reached90 = Double(frame) / 120 }
    }
    #expect((reached90 ?? 0) >= 0.2, "open reaches 90% too soon: \(reached90 ?? 0) s")
    #expect(largestStep <= 0.06, "a frame moves \(largestStep) of the travel")
    #expect((model.frame(at: 1.1)!.opacity[home] ?? 0) > 0.05, "content grows in with the shell")
    #expect((model.frame(at: 1.1)!.opacity[home] ?? 0) < 0.7)
    #expect((model.frame(at: 1.36)!.opacity[home] ?? 0) > 0.99, "sharp as the shell lands")
    #expect((model.frame(at: 1.12)!.chrome) < 0.01, "the tab bar waits for the shell")
    #expect((model.frame(at: 1.4)!.chrome) > 0.99)
    model.settle(at: 3)
    model.retarget(closedTarget, at: 3, animated: true)
    #expect(model.transition?.motion.response == NotchMotion.Spring.close.response)
    #expect(model.transition?.motion.damping == NotchMotion.Spring.close.damping)
    #expect((model.frame(at: 3.008)!.opacity[home] ?? 0) > 0.9, "not cut on frame 1")
    #expect((model.frame(at: 3.1)!.opacity[home] ?? 0) < 0.5, "content leaving early")
    #expect((model.frame(at: 3.14)!.opacity[home] ?? 0) == 0)
    var minWidth = CGFloat.infinity
    for ms in 0...600 { minWidth = min(minWidth, model.frame(at: 3 + Double(ms) / 1000)!.outline.size.width) }
    #expect(minWidth > closed.size.width * 0.98, "no dip below the compact island")
  }

  /// The shell is laid out at one size for the whole of a transition (the largest outline it passes
  /// through) and the outline never leaves that box, so a frame of motion is a clip change and no
  /// layout pass. At rest the box is the outline.
  @Test func theLayoutBoxIsConstantThroughATransition() {
    var model = IslandStageModel()
    let home = page(.home), clipboard = page(.clipboard)
    let closedTarget = IslandStageTarget(open: false, slot: .compact, outline: closed)
    model.retarget(closedTarget, at: 0, animated: false)
    #expect(model.frame(at: 0)!.layoutSize == closed.size)
    for (target, start, box) in [
      (openTarget(home, 560, 200), 1.0, CGSize(width: 560, height: 200)),
      (openTarget(clipboard, 620, 300), 3.0, CGSize(width: 620, height: 300)),
      (openTarget(home, 560, 200), 5.0, CGSize(width: 620, height: 300)),
      (closedTarget, 7.0, CGSize(width: 560, height: 200)),
    ] {
      model.retarget(target, at: start, animated: true)
      for ms in 0...900 {
        let frame = model.frame(at: start + Double(ms) / 1000)!
        #expect(frame.layoutSize == box, "box changed at \(ms) ms")
        #expect(frame.outline.size.width <= box.width + 0.001 && frame.outline.size.height <= box.height + 0.001)
      }
      model.settle(at: start + 1.5)
      #expect(model.frame(at: start + 1.5)!.layoutSize == target.outline.size, "at rest the box is the outline")
    }
    // A retarget mid-flight keeps the interrupted transition's box: the outline is still coasting.
    model.retarget(openTarget(clipboard, 620, 300), at: 10, animated: true)
    model.retarget(closedTarget, at: 10.1, animated: true)
    #expect(model.frame(at: 10.1)!.layoutSize == CGSize(width: 620, height: 300))
  }

  /// What sits under the shell (the tab bar) stays on the island's real bottom edge: the layout
  /// box's bottom plus `edgeLift` is the outline's bottom on every frame, with no jump when a
  /// transition ends and the box snaps to the new size (a shrink left the tab bar low, then it jumped).
  @Test func theBottomEdgeIsContinuousWhenTheLayoutBoxSnaps() {
    var model = IslandStageModel()
    let home = page(.home), clipboard = page(.clipboard)
    model.retarget(openTarget(clipboard, 620, 300), at: 0, animated: false)
    model.retarget(openTarget(home, 560, 200), at: 1, animated: true)
    var last = 300.0
    for ms in 0...1500 {
      let t = 1 + Double(ms) / 1000
      model.settle(at: t)
      let frame = model.frame(at: t)!
      let bottom = Double(frame.layoutSize.height + frame.edgeLift)
      #expect(abs(bottom - Double(frame.outline.size.height)) < 0.001)
      #expect(abs(bottom - last) < 3, "bottom edge jumps \(bottom - last) pt at \(ms) ms")
      last = bottom
    }
    #expect(model.transition == nil && abs(last - 200) < 0.5)
  }

  /// Pages built ahead: every open builds only its own page. The still ones stay mounted while the
  /// island is closed; the ones that animate are dropped when the close lands and must not come back
  /// all at once in the next open's first frame (they did: a stalled first frame on every reopen).
  @Test func pagesBuiltAheadDoNotAllMountOnReopen() {
    var model = IslandStageModel()
    let home = page(.home), clipboard = page(.clipboard), music = page(.music)
    let closedTarget = IslandStageTarget(open: false, slot: .compact, outline: closed)
    model.retarget(closedTarget, at: 0, animated: false)
    model.retarget(openTarget(home, 560, 200), at: 1, animated: true)
    model.settle(at: 3)
    model.setWarm(clipboard, layout: layout(620, 300), keepWhileClosed: true)
    model.setWarm(music, layout: layout(420, 180))
    #expect(Set(model.mountedSlots(at: 3)) == [home, clipboard, music])
    model.retarget(closedTarget, at: 4, animated: true)
    #expect(Set(model.mountedSlots(at: 4.05)).isSuperset(of: [home, clipboard, music]), "nothing torn down mid-close")
    model.settle(at: 6)
    #expect(Set(model.mountedSlots(at: 6)) == [.compact, clipboard], "closed: only the still page stays")
    model.retarget(openTarget(home, 560, 200), at: 7, animated: true)
    #expect(Set(model.mountedSlots(at: 7)) == [.compact, home, clipboard], "the reopen builds its own page only")
    // Switching to the kept page builds nothing new.
    model.settle(at: 9)
    model.retarget(openTarget(clipboard, 620, 300), at: 9, animated: true)
    #expect(Set(model.mountedSlots(at: 9)) == [home, clipboard])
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

  /// Switching between two pages that are both already mounted changes the published target, so
  /// the views learn at once which page is live (the mounted set itself does not change).
  @Test func aSwitchBetweenMountedPagesPublishesTheNewTarget() {
    let stage = IslandStage()
    func open(_ page: IslandPage, _ width: CGFloat, _ height: CGFloat) -> IslandStageTarget {
      IslandStageTarget(
        open: true, slot: .page(MorphContentKey(page: page, activity: nil)),
        outline: IslandOutline(size: CGSize(width: width, height: height), expansion: 1),
        layout: IslandSlotLayout(natural: CGSize(width: width, height: height), scale: 1,
                                 size: CGSize(width: width, height: height), insets: EdgeInsets()))
    }
    let home = open(.home, 560, 200), clipboard = open(.clipboard, 620, 300)
    stage.transition(to: home, animated: true)
    // Both pages are built ahead, as they are a moment after an open.
    stage.warm(home.slot, layout: home.layout)
    stage.warm(clipboard.slot, layout: clipboard.layout, keepWhileClosed: true)
    #expect(Set(stage.slots) == [home.slot, clipboard.slot])
    #expect(stage.targetSlot == home.slot)
    var changes = 0
    let watch = stage.objectWillChange.sink { changes += 1 }
    stage.transition(to: clipboard, animated: true)
    #expect(Set(stage.slots) == [home.slot, clipboard.slot], "nothing mounted or dropped")
    #expect(stage.targetSlot == clipboard.slot)
    #expect(changes >= 1, "the views were told")
    watch.cancel()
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
