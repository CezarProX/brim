import SwiftUI

/// One thing the island can show in its content stage.
enum IslandSlot: Hashable {
  /// The closed island's row (activity, glances, HUD, notification wing).
  case compact
  /// A page of the open island, with the card or widget it shows.
  case page(MorphContentKey)
  /// A card that takes the open island over: a notification, a drop's tiles, Transform, LocalSend.
  case card(IslandCard)
}

enum IslandCard: Hashable {
  case notification, convert, localSend, dropTargets
}

/// How an open slot is laid out: at its own final size from its first frame, anchored top-centre,
/// so the moving outline reveals it and text never reflows during a resize.
struct IslandSlotLayout: Equatable {
  /// The size the content is built for, before the open scale.
  var natural: CGSize
  var scale: CGFloat
  /// The open shell's size for this slot.
  var size: CGSize
  var insets: EdgeInsets
}

/// The shell's outline: size, corner blend (0 closed, 1 open) and horizontal offset.
struct IslandOutline: Equatable {
  var size: CGSize
  var expansion: CGFloat
  var offsetX: CGFloat = 0

  static func lerp(_ a: IslandOutline, _ b: IslandOutline, _ t: Double) -> IslandOutline {
    let k = CGFloat(t)
    return IslandOutline(
      size: CGSize(width: max(0, a.size.width + (b.size.width - a.size.width) * k),
                   height: max(0, a.size.height + (b.size.height - a.size.height) * k)),
      expansion: a.expansion + (b.expansion - a.expansion) * k,
      offsetX: a.offsetX + (b.offsetX - a.offsetX) * k)
  }
}

/// Where the island is going: open or closed, which slot, and the outline it ends at.
struct IslandStageTarget: Equatable {
  var open: Bool
  var slot: IslandSlot
  var outline: IslandOutline
  /// The slot's layout (open slots only).
  var layout: IslandSlotLayout?
}

/// Everything visible at one moment, as a function of one progress value.
struct IslandStageFrame: Equatable {
  var outline: IslandOutline
  /// 0 closed, 1 open: the black over the glass, the rim, the capsule and the halo follow it.
  var openness: Double
  /// Each mounted slot's share, 0...1.
  var opacity: [IslandSlot: Double]
  /// The slot arriving (it grows from `arrivingScale`).
  var arriving: IslandSlot
  /// The transition's spring progress (1 at rest).
  var progress: Double
  /// The open chrome's share (tab bar, halo): 1 open, 0 closed, on its own clock.
  var chrome: Double
  /// How the arriving slot starts: its scale and its blur at zero opacity.
  var arrivingScale: CGFloat = 1
  var maxBlur: CGFloat = 8
  /// The size the shell is LAID OUT at: constant through a transition (the largest outline it
  /// passes through), the outline's own at rest. Only the clip follows the moving outline, so a
  /// frame of motion costs no layout pass (laid out at the moving size, SwiftUI re-measured the
  /// whole island on every frame: ~60% of the main thread's time during an open).
  var layoutSize: CGSize = .zero

  /// How far the outline's bottom edge is above the layout box's (zero or negative): what is laid
  /// out below the box moves by this to stay on the island's real edge.
  var edgeLift: CGFloat { min(0, outline.size.height - layoutSize.height) }

  static func resting(_ target: IslandStageTarget) -> IslandStageFrame {
    IslandStageFrame(outline: target.outline, openness: target.open ? 1 : 0, opacity: [target.slot: 1],
                     arriving: target.slot, progress: 1, chrome: target.open ? 1 : 0,
                     layoutSize: target.outline.size)
  }
}

/// The transition engine's state, pure: one transition at a time, from whatever is on screen to a
/// target. The outline and openness ride one spring; each slot's opacity and the chrome follow the
/// kind's choreography on their own clock (`IslandTimeline`), in seconds since the change. A new
/// target mid-flight starts from the current outline, openness, opacities and chrome, with the
/// outline's current velocity, so every change is continuous.
struct IslandStageModel {
  struct Transition: Equatable {
    var kind: IslandTransitionKind
    var start: Double
    var motion: IslandSpringMotion
    var from: IslandOutline
    var to: IslandOutline
    var fromOpenness: Double
    var toOpenness: Double
    var target: IslandSlot
    /// Opacities when the transition started; the target rises from its own, the rest fade.
    var startOpacity: [IslandSlot: Double]
    var fromChrome: Double
    var toChrome: Double
    /// The speed preset the choreography's seconds are scaled by.
    var timeScale: Double
    /// The box the shell is laid out in for the whole transition (see `IslandStageFrame.layoutSize`).
    var layoutSize: CGSize
  }

  private(set) var target: IslandStageTarget?
  private(set) var transition: Transition?
  /// The last layout each open slot was shown with (an outgoing slot keeps its own).
  private(set) var layouts: [IslandSlot: IslandSlotLayout] = [:]
  /// Animation speed preset (durations multiply by it).
  var speedScale: Double = 1
  /// Reduce Motion: every change is a crossfade on a critically damped spring, no overshoot.
  var reduceMotion = false

  /// What is on screen at `t`, or nil before the first target.
  func frame(at t: Double) -> IslandStageFrame? {
    guard let target else { return nil }
    guard let transition else { return .resting(target) }
    let elapsed = max(0, t - transition.start)
    let p = transition.motion.value(elapsed)
    let settledP = min(1, max(0, p))
    let kind = transition.kind, scale = transition.timeScale
    var opacity: [IslandSlot: Double] = [:]
    for (slot, start) in transition.startOpacity where slot != transition.target {
      let value = start * IslandTimeline.leaving(elapsed, kind, scale: scale)
      if value > 0.0005 { opacity[slot] = value }
    }
    let start = transition.startOpacity[transition.target] ?? 0
    opacity[transition.target] = start + (1 - start) * IslandTimeline.arriving(elapsed, kind, scale: scale)
    let choreography = IslandTimeline.choreography(kind)
    let c = choreography.chrome.phase(elapsed, scale: scale)
    let chromeEase = c * c * (3 - 2 * c)
    // The outline never leaves the layout box: a spring's ~1% overshoot past the largest size is
    // flattened rather than drawn outside what was laid out.
    var outline = IslandOutline.lerp(transition.from, transition.to, p)
    outline.size = CGSize(width: min(outline.size.width, transition.layoutSize.width),
                          height: min(outline.size.height, transition.layoutSize.height))
    return IslandStageFrame(
      outline: outline,
      openness: transition.fromOpenness + (transition.toOpenness - transition.fromOpenness) * settledP,
      opacity: opacity, arriving: transition.target, progress: p,
      chrome: transition.fromChrome + (transition.toChrome - transition.fromChrome) * chromeEase,
      arrivingScale: choreography.arrivingScale, maxBlur: choreography.maxBlur,
      layoutSize: transition.layoutSize)
  }

  /// Pages built ahead of time and kept mounted, hidden, with the layout each has when it is
  /// shown: switching to one builds nothing. Those in `keptWhileClosed` (pages that do not animate
  /// while hidden) stay mounted when the island is closed too, so an open builds only its own page.
  private(set) var warm: [IslandSlot: IslandSlotLayout] = [:]
  private(set) var keptWhileClosed: Set<IslandSlot> = []

  mutating func setWarm(_ slot: IslandSlot, layout: IslandSlotLayout?, keepWhileClosed: Bool = false) {
    warm[slot] = layout
    if layout != nil, keepWhileClosed { keptWhileClosed.insert(slot) } else { keptWhileClosed.remove(slot) }
  }

  /// The layout a slot is shown with: the last it was shown at, else its ahead-of-time one.
  func layout(for slot: IslandSlot) -> IslandSlotLayout? { layouts[slot] ?? warm[slot] }

  /// The slots to keep in the view tree at `t`: anything still showing (a page that is leaving stays
  /// live until it has faded, so AppKit-hosted pages are never torn down mid-fade), the warm pages
  /// while the island is open or moving, and the target, drawn last (on top). The order is stable,
  /// so a slot keeps its place while the set changes.
  func mountedSlots(at t: Double) -> [IslandSlot] {
    guard let target else { return [] }
    var others = Set(frame(at: t)?.opacity.filter { $0.value > 0.0005 }.map(\.key) ?? [])
    // The still pages built ahead stay mounted while the island is closed too. Dropped on close,
    // each was rebuilt on every open (60-225 ms of stalled main thread per page, filmed: all of
    // them in the open's first frame, or one after another just after it).
    if target.open || transition != nil {
      others.formUnion(warm.keys)
    } else {
      others.formUnion(warm.keys.filter { keptWhileClosed.contains($0) })
    }
    others.remove(target.slot)
    return others.sorted { String(describing: $0) < String(describing: $1) } + [target.slot]
  }

  /// Moves the running transition's start to `t` if nothing of it has been on screen yet: a page
  /// built in the update that started it can hold the main thread, and the motion then starts when
  /// frames do, instead of jumping ahead by the stall.
  mutating func rebaseStart(to t: Double) {
    guard var running = transition, t > running.start else { return }
    running.start = t
    transition = running
  }

  func isSettled(at t: Double) -> Bool {
    guard let transition else { return true }
    let elapsed = t - transition.start
    return transition.motion.isSettled(elapsed)
      && elapsed >= IslandTimeline.choreographyEnd(transition.kind, scale: transition.timeScale)
  }

  /// Drops a finished transition, so the frame is the target's resting one.
  mutating func settle(at t: Double) {
    guard transition != nil, isSettled(at: t) else { return }
    transition = nil
    dropWarmIfClosed()
  }

  /// Once the island has closed, the hidden pages that animate on their own go (kept mounted they
  /// cost ~50% of a core at rest). They must also leave `warm`: every page still registered there
  /// is mounted in the first frame of the next open, all at once.
  private mutating func dropWarmIfClosed() {
    guard target?.open == false else { return }
    warm = warm.filter { keptWhileClosed.contains($0.key) }
  }

  /// The kind of change from `old` to `new`.
  static func kind(from old: IslandStageTarget, to new: IslandStageTarget) -> IslandTransitionKind? {
    if old.open != new.open { return new.open ? .open : .close }
    if old.slot != new.slot { return new.open ? .page : .resize }
    if old.outline != new.outline { return .resize }
    return nil
  }

  /// Moves toward `new` from what is on screen at `t`. Unanimated (the first target, or a render),
  /// it lands at once.
  mutating func retarget(_ new: IslandStageTarget, at t: Double, animated: Bool) {
    if let layout = new.layout { layouts[new.slot] = layout }
    guard let old = target, animated else {
      target = new
      transition = nil
      dropWarmIfClosed()
      return
    }
    guard let kind = Self.kind(from: old, to: new) else {
      target = new
      return
    }
    let current = frame(at: t) ?? .resting(old)
    var startOpacity = current.opacity.filter { $0.value > 0.0005 }
    if startOpacity[new.slot] == nil { startOpacity[new.slot] = 0 }
    let spring = reduceMotion
      ? NotchMotion.Spring(response: 0.3, damping: 1)
      : Self.spring(kind, open: new.open, from: current.outline, to: new.outline)
    let velocity = Self.carriedVelocity(transition, at: t, into: current.outline, new.outline)
    // A retarget keeps the box of the transition it interrupts: the outline may still be coasting
    // toward the old target for a few frames.
    let box = transition?.layoutSize ?? .zero
    let layoutSize = CGSize(
      width: max(current.outline.size.width, new.outline.size.width, box.width),
      height: max(current.outline.size.height, new.outline.size.height, box.height))
    target = new
    transition = Transition(
      kind: kind, start: t,
      motion: IslandSpringMotion(response: spring.response * speedScale, damping: spring.damping,
                                 initialVelocity: reduceMotion ? 0 : velocity),
      from: current.outline, to: new.outline, fromOpenness: current.openness, toOpenness: new.open ? 1 : 0,
      target: new.slot, startOpacity: startOpacity,
      fromChrome: current.chrome, toChrome: new.open ? 1 : 0, timeScale: reduceMotion ? 0.8 : speedScale,
      layoutSize: layoutSize)
    pruneLayouts(keeping: Set(startOpacity.keys))
  }

  private mutating func pruneLayouts(keeping slots: Set<IslandSlot>) {
    layouts = layouts.filter { slots.contains($0.key) }
  }

  /// The spring for a change: open and close as approved, page changes on the page spring, and a
  /// closed island resizing on the open spring when it grows (the HUD card) and the close one when
  /// it shrinks.
  static func spring(_ kind: IslandTransitionKind, open: Bool, from: IslandOutline, to: IslandOutline) -> NotchMotion.Spring {
    guard kind == .resize, !open else { return IslandTimeline.spring(kind) }
    let grows = to.size.width * to.size.height >= from.size.width * from.size.height
    return grows ? NotchMotion.Spring.open : NotchMotion.Spring.close
  }

  /// The outline's velocity at `t` under the old transition, as progress per second of the new one
  /// along its larger dimension, so a retarget keeps the shell moving at the speed it had.
  static func carriedVelocity(_ old: Transition?, at t: Double, into from: IslandOutline, _ to: IslandOutline) -> Double {
    guard let old else { return 0 }
    let vp = old.motion.velocity(t - old.start)
    let vw = Double(old.to.size.width - old.from.size.width) * vp
    let vh = Double(old.to.size.height - old.from.size.height) * vp
    let dw = Double(to.size.width - from.size.width)
    let dh = Double(to.size.height - from.size.height)
    let (v, d) = abs(dw) >= abs(dh) ? (vw, dw) : (vh, dh)
    guard abs(d) > 1 else { return 0 }
    return min(12, max(-12, v / d))
  }
}
