import AppKit
import QuartzCore
import SwiftUI

/// The island's transition engine: the single owner of every change of what the island shows
/// (closed ↔ open, page to page, widget grid ↔ opened widget, a card taking over, a resize). Each
/// change has one progress value on one spring, ticked by the display link, and the stage's views
/// read everything they draw from `clock.frame`: the outline, the material, each slot's opacity, blur
/// and scale. Nothing in the stage animates on its own.
///
/// Entry point: `transition(to:)`, called from one place, `NotchShelfView`'s derived target, so the
/// controller, the demo and the film harness all go through it.
@MainActor
final class IslandStage: ObservableObject {
  /// The slots in the view tree; changes only when one is mounted or dropped.
  @Published private(set) var slots: [IslandSlot] = []
  /// The slot the island is going to. Published: a switch between two pages that are both already
  /// mounted changes no other published value, and the stage's views must still learn the new
  /// target at once (which page takes clicks and the keyboard, which is frozen).
  @Published private(set) var targetSlot: IslandSlot?
  /// The open chrome (tab bar) is in the view tree: true from the moment it starts to show until it
  /// has gone. Changes twice per open/close, unlike the clock.
  @Published private(set) var chromeMounted = false
  /// The per-frame values, observed only by the stage's small modifiers.
  let clock = IslandStageClock()
  private(set) var model = IslandStageModel()
  private var driver: IslandDisplayLinkDriver?

  /// No frame of the running transition has been drawn yet (see `IslandStageModel.rebaseStart`).
  private var awaitingFirstFrame = false
  private var watchdog: Task<Void, Never>?

  /// The layout an open slot is shown with (the last it was shown at, else its ahead-of-time one).
  func layout(for slot: IslandSlot) -> IslandSlotLayout? { model.layout(for: slot) }
  var target: IslandStageTarget? { model.target }
  /// A transition is playing.
  var isMoving: Bool { model.transition != nil }

  /// `defaults write io.github.cezarprox.brim debugIslandFrames 1`: logs each transition's frame
  /// count and its longest gap between display frames, to tell a stalled main thread from the motion.
  private let frameLog = IslandFrameLog()

  /// Builds `slot` ahead of time, hidden, at `layout` (nil drops it), a page at a time. False if it
  /// was already built at that layout.
  @discardableResult
  func warm(_ slot: IslandSlot, layout: IslandSlotLayout?, keepWhileClosed: Bool = false,
            now: Double = CACurrentMediaTime()) -> Bool {
    guard model.warm[slot] != layout || model.keptWhileClosed.contains(slot) != keepWhileClosed else { return false }
    model.setWarm(slot, layout: layout, keepWhileClosed: keepWhileClosed)
    publish(at: now)
    return true
  }

  /// Moves the island toward `target` from whatever is on screen now. Unanimated before the first
  /// target and when `animated` is false.
  func transition(to target: IslandStageTarget, animated: Bool, reduceMotion: Bool = false,
                  speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale,
                  now: Double = CACurrentMediaTime()) {
    guard target != model.target else { return }
    model.reduceMotion = reduceMotion
    model.speedScale = speedScale
    // Without a display link (a view not in a window: offscreen renders, tests) nothing would ever
    // tick the transition, so it lands at once: what is drawn is always the settled state.
    let ticking = driver?.canTick ?? false
    model.retarget(target, at: now, animated: animated && ticking && model.target != nil)
    awaitingFirstFrame = model.transition != nil
    publish(at: now)
    if model.transition != nil {
      driver?.start()
      watchForStall()
    }
  }

  /// If the display link never fires for a transition (a window that stopped drawing), the island
  /// lands rather than staying frozen part-way.
  private func watchForStall() {
    watchdog?.cancel()
    watchdog = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      guard let self, !Task.isCancelled, self.awaitingFirstFrame, self.model.transition != nil else { return }
      self.settle()
    }
  }

  /// Lands any transition in flight at once (tests that render a moment after a change).
  func settle() {
    guard let target = model.target else { return }
    model.retarget(target, at: CACurrentMediaTime(), animated: false)
    awaitingFirstFrame = false
    publish(at: CACurrentMediaTime())
    driver?.stop()
  }

  /// One display frame: `time` is when it will be on screen.
  func tick(_ time: Double) {
    frameLog.frame(at: time, kind: model.transition?.kind)
    if awaitingFirstFrame {
      awaitingFirstFrame = false
      // The first frame shows one frame of motion, however long the update that started it took.
      model.rebaseStart(to: time - 1.0 / 120)
    }
    model.settle(at: time)
    publish(at: time)
    if model.transition == nil {
      frameLog.finish()
      driver?.stop()
    }
  }

  /// The view whose display link ticks the stage (the island's window).
  func attach(to view: NSView) {
    if driver?.view === view { return }
    driver?.stop()
    driver = IslandDisplayLinkDriver(view: view) { [weak self] time in self?.tick(time) }
    if model.transition != nil { driver?.start() }
  }

  private func publish(at time: Double) {
    var quiet = Transaction()
    quiet.disablesAnimations = true
    withTransaction(quiet) {
      let frame = model.frame(at: time)
      if clock.frame != frame { clock.frame = frame }
      let mounted = model.mountedSlots(at: time)
      if Set(mounted) != Set(slots) { slots = mounted }
      if targetSlot != model.target?.slot { targetSlot = model.target?.slot }
      let chrome = (frame?.chrome ?? 0) > 0
      if chrome != chromeMounted { chromeMounted = chrome }
    }
  }
}

/// The stage's per-frame values. Only the stage's modifiers observe it, so a tick re-renders them
/// and not the pages inside.
@MainActor
final class IslandStageClock: ObservableObject {
  @Published var frame: IslandStageFrame?
}

/// Ticks a closure on the display link of a view's screen while running.
@MainActor
final class IslandDisplayLinkDriver: NSObject {
  weak var view: NSView?
  private let step: (Double) -> Void
  private var link: CADisplayLink?

  init(view: NSView, step: @escaping (Double) -> Void) {
    self.view = view
    self.step = step
  }

  func start() {
    guard link == nil, let view else { return }
    let link = view.displayLink(target: self, selector: #selector(fire(_:)))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  /// The view is in a window that is on screen, so its display link will fire (a window that was
  /// never ordered in, as offscreen renders use, has none).
  var canTick: Bool {
    guard let window = view?.window else { return false }
    return window.isVisible && window.screen != nil
  }

  @objc private func fire(_ link: CADisplayLink) {
    step(link.targetTimestamp)
  }
}

/// Per-transition frame timing, on demand (`debugIslandFrames`), for checking smoothness on a real screen.
@MainActor
final class IslandFrameLog {
  private var kind: IslandTransitionKind?
  private var first: Double = 0
  private var last: Double = 0
  private var frames = 0
  private var longest: Double = 0
  private let enabled = UserDefaults.standard.bool(forKey: "debugIslandFrames")

  func frame(at time: Double, kind: IslandTransitionKind?) {
    guard enabled, let kind else { return }
    if frames == 0 || self.kind != kind {
      finish()
      self.kind = kind
      first = time
    } else {
      longest = max(longest, time - last)
    }
    last = time
    frames += 1
  }

  func finish() {
    guard enabled, frames > 1, let kind else { frames = 0; return }
    let span = (last - first) * 1000
    NSLog("BrimIslandFrames %@ frames=%d span=%.0fms longestGap=%.1fms", "\(kind)", frames, span, longest * 1000)
    frames = 0
    longest = 0
  }
}
