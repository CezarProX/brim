import AppKit
import SwiftUI

// The stage's views. Each reads the engine's current frame (`IslandStageClock`) and applies it as a
// plain value every display frame: no SwiftUI animation, transition or delay is involved, so the
// outline, the glass, every slot and the chrome are on one clock. `fallback` is the resting frame
// of the view's own target, used before the engine has one (first render, render tests).

/// The island's outline drawn top-centre inside a larger box: the shape the shell is clipped to
/// while it is laid out at its transition's constant size.
struct IslandOutlineShape: Shape {
  var size: CGSize
  var expansion: CGFloat
  var floating: Bool
  var closedHeight: CGFloat

  func path(in rect: CGRect) -> Path {
    let box = CGRect(x: rect.midX - size.width / 2, y: rect.minY, width: size.width, height: size.height)
    return NotchSurfaceShape(expansion: expansion, floating: floating, closedHeight: closedHeight).path(in: box)
  }
}

/// The shell's frame and clip. The frame is the transition's layout box, the same on every frame of
/// it; only the clip is the in-flight outline. So a frame of motion changes a clip path and nothing
/// is measured or placed again (framed at the moving outline, the whole island was laid out again
/// 120 times a second).
struct IslandStageOutline: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  let floating: Bool
  let closedHeight: CGFloat

  func body(content: Content) -> some View {
    let frame = clock.frame ?? fallback
    let outline = frame.outline
    content
      .frame(width: frame.layoutSize.width, height: frame.layoutSize.height, alignment: .top)
      .clipShape(IslandOutlineShape(size: outline.size, expansion: outline.expansion, floating: floating,
                                    closedHeight: closedHeight))
  }
}

/// A clear box the size of the in-flight outline, top-centre over the shell's layout box: what rides
/// the island's real edges (the bubbles, the rim, the hairline) is attached to it, so only these
/// small pieces are laid out as the outline moves.
struct IslandStageEdgeBox<Inner: View>: View {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  @ViewBuilder let content: (IslandOutline) -> Inner

  var body: some View {
    let outline = (clock.frame ?? fallback).outline
    content(outline)
      .frame(width: outline.size.width, height: outline.size.height, alignment: .top)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }
}

/// The in-flight outline for the glass outside the clip (`ShellSystemGlass` reads it).
struct IslandStageGlassMask: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  let floating: Bool
  let closedHeight: CGFloat
  /// False where nothing below reads the mask: no environment write per frame.
  var enabled = true

  func body(content: Content) -> some View {
    if enabled {
      let outline = (clock.frame ?? fallback).outline
      content.environment(\.shellGlassMask, ShellGlassMask(
        size: outline.size, expansion: outline.expansion, floating: floating, closedHeight: closedHeight))
    } else {
      content
    }
  }
}

/// The island group's horizontal offset (the closed pill re-centred with its bubbles).
struct IslandStageOffset: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame

  func body(content: Content) -> some View {
    content.offset(x: (clock.frame ?? fallback).outline.offsetX)
  }
}

private struct IslandPageActiveKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  /// False while a page is mounted ahead of time or leaving: it must not take focus or start work.
  var islandPageActive: Bool {
    get { self[IslandPageActiveKey.self] }
    set { self[IslandPageActiveKey.self] = newValue }
  }
}

/// One slot in the stage: its share of the transition as opacity, blur and (arriving) scale.
struct IslandSlotPresence: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let slot: IslandSlot
  let fallback: IslandStageFrame
  /// The slot the island is going to; only it takes clicks.
  let isTarget: Bool

  func body(content: Content) -> some View {
    let frame = clock.frame ?? fallback
    let look = IslandTimeline.look(opacity: frame.opacity[slot] ?? 0, arriving: frame.arriving == slot,
                                   arrivingScale: frame.arrivingScale, maxBlur: frame.maxBlur)
    content
      .blur(radius: look.blur)
      .scaleEffect(look.scale, anchor: .top)
      .opacity(look.opacity)
      .allowsHitTesting(isTarget && look.opacity > 0.5)
  }
}

/// The black over the island's glass: thins as the island opens, closes over it as it shuts.
struct IslandBlackOverGlass: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame

  func body(content: Content) -> some View {
    content.opacity(IslandTimeline.blackOverGlass(openness: (clock.frame ?? fallback).openness))
  }
}

/// Mounts `content` only while the open chrome shows: for AppKit-backed chrome (the halo's blur)
/// that cannot fade, it appears once the card has nearly opened and goes as the close starts.
struct IslandOpenChromeGate<Inner: View>: View {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  @ViewBuilder let content: (IslandOutline) -> Inner

  var body: some View {
    let frame = clock.frame ?? fallback
    if frame.chrome >= 0.999 {
      content(frame.outline)
    }
  }
}

/// One slot's content. A page that is not the one showing (built ahead, or leaving) is frozen: the
/// island's own re-renders (its timer, hover, activities) do not rebuild it, only its own models
/// do. Unfrozen, every re-render of the island rebuilt each hidden page from its root.
struct IslandSlotHost: View, Equatable {
  let slot: IslandSlot
  let frozen: Bool
  let layout: IslandSlotLayout?
  let view: AnyView

  static func == (a: IslandSlotHost, b: IslandSlotHost) -> Bool {
    a.frozen && b.frozen && a.slot == b.slot && a.layout == b.layout
  }

  var body: some View { view }
}

/// The two-slot (or more, mid-retarget) content stage: every mounted slot at once, each at its own
/// layout, its share of the transition applied by `IslandSlotPresence`. A slot is mounted and dropped
/// without a transition; it fades only through the engine.
struct IslandStageSlots: View {
  @ObservedObject var stage: IslandStage
  let fallback: IslandStageFrame
  let content: (IslandSlot) -> AnyView

  var body: some View {
    let slots = stage.slots.isEmpty ? [fallback.arriving] : stage.slots
    let target = stage.targetSlot ?? fallback.arriving
    ZStack(alignment: .top) {
      ForEach(slots, id: \.self) { slot in
        EquatableView(content: IslandSlotHost(
          slot: slot, frozen: slot != target && slot != .compact, layout: stage.layout(for: slot),
          view: content(slot)))
          .environment(\.islandPageActive, slot == target)
          .modifier(IslandSlotPresence(clock: stage.clock, slot: slot, fallback: fallback, isTarget: slot == target))
          .transition(.identity)
      }
    }
  }
}

/// Chrome mounted only while the open card shows it (the navigation capsule): it fades and drops in
/// over the end of the open and goes at the start of the close, on the engine's clock.
struct IslandChromePresence<Inner: View>: View {
  /// Observed for `chromeMounted` only, which changes twice per open/close. The per-frame fade is
  /// `IslandChromeLook`, a modifier: observing the clock here rebuilt the whole chrome (the tab bar,
  /// every button in it) on each of a transition's frames.
  @ObservedObject var stage: IslandStage
  let fallback: IslandStageFrame
  var drop: CGFloat = 0
  let enabled: Bool
  @ViewBuilder let content: () -> Inner

  var body: some View {
    let mounted = stage.target == nil ? fallback.chrome > 0 : stage.chromeMounted
    if enabled && mounted {
      content().modifier(IslandChromeLook(clock: stage.clock, fallback: fallback, drop: drop))
    }
  }
}

/// The open chrome's share of the transition, applied to already-built chrome.
struct IslandChromeLook: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  let drop: CGFloat

  func body(content: Content) -> some View {
    let frame = clock.frame ?? fallback
    let shown = frame.chrome
    content
      .opacity(shown)
      // The chrome is laid out under the shell's layout box, which is constant through a transition
      // and snaps to the new size when it ends; `edgeLift` keeps it on the island's real bottom edge
      // meanwhile (without it the tab bar sat under the old, larger size and jumped up at the end).
      .offset(y: frame.edgeLift - drop * CGFloat(1 - shown))
      .allowsHitTesting(shown > 0.5)
  }
}

/// Frames already-built content at the in-flight outline, top-centre over the shell's layout box
/// (the compact row, the bubbles): the content is laid out as the outline moves, not rebuilt.
struct IslandStageEdgeFrame: ViewModifier {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame

  func body(content: Content) -> some View {
    let outline = (clock.frame ?? fallback).outline
    content
      .frame(width: outline.size.width, height: outline.size.height, alignment: .top)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }
}

/// The glass's lower lip on the in-flight outline, there while the island is open or moving.
struct IslandStageRim: View {
  @ObservedObject var clock: IslandStageClock
  let fallback: IslandStageFrame
  let floating: Bool
  let closedHeight: CGFloat

  var body: some View {
    let frame = clock.frame ?? fallback
    ShellRimView(shape: NotchSurfaceShape(expansion: frame.outline.expansion, floating: floating,
                                          closedHeight: closedHeight))
      .frame(width: frame.outline.size.width, height: frame.outline.size.height)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .opacity(min(1, max(0, frame.openness * 4)))
  }
}

/// An invisible view that gives the stage its window's display link.
struct IslandStageClockHost: NSViewRepresentable {
  let stage: IslandStage

  func makeNSView(context: Context) -> HostView {
    let view = HostView()
    view.stage = stage
    return view
  }

  func updateNSView(_ view: HostView, context: Context) {
    view.stage = stage
    view.attachIfReady()
  }

  final class HostView: NSView {
    weak var stage: IslandStage?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      attachIfReady()
    }

    func attachIfReady() {
      guard window != nil, let stage else { return }
      MainActor.assumeIsolated { stage.attach(to: self) }
    }
  }
}
