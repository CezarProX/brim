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
  /// The per-frame values, observed only by the stage's small modifiers.
  let clock = IslandStageClock()
  private(set) var model = IslandStageModel()
  private var driver: IslandDisplayLinkDriver?

  /// No frame of the running transition has been drawn yet (see `IslandStageModel.rebaseStart`).
  private var awaitingFirstFrame = false

  /// The layout an open slot is shown with (the last it was shown at, else its ahead-of-time one).
  func layout(for slot: IslandSlot) -> IslandSlotLayout? { model.layout(for: slot) }
  var target: IslandStageTarget? { model.target }

  /// Builds `slot` ahead of time, hidden, at `layout` (nil drops it). Call once the island has
  /// opened, a page at a time.
  func warm(_ slot: IslandSlot, layout: IslandSlotLayout?, now: Double = CACurrentMediaTime()) {
    guard model.warm[slot] != layout else { return }
    model.setWarm(slot, layout: layout)
    publish(at: now)
  }

  /// Moves the island toward `target` from whatever is on screen now. Unanimated before the first
  /// target and when `animated` is false.
  func transition(to target: IslandStageTarget, animated: Bool, reduceMotion: Bool = false,
                  speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale,
                  now: Double = CACurrentMediaTime()) {
    guard target != model.target else { return }
    model.reduceMotion = reduceMotion
    model.speedScale = speedScale
    model.retarget(target, at: now, animated: animated && model.target != nil)
    awaitingFirstFrame = model.transition != nil
    publish(at: now)
    if model.transition != nil { driver?.start() }
  }

  /// One display frame: `time` is when it will be on screen.
  func tick(_ time: Double) {
    if awaitingFirstFrame {
      awaitingFirstFrame = false
      // The first frame shows one frame of motion, however long the update that started it took.
      model.rebaseStart(to: time - 1.0 / 120)
    }
    model.settle(at: time)
    publish(at: time)
    if model.transition == nil { driver?.stop() }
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

  @objc private func fire(_ link: CADisplayLink) {
    step(link.targetTimestamp)
  }
}
