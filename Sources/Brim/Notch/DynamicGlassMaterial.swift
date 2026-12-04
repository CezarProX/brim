import AppKit
import SwiftUI

/// The open island's surface: pure black around the camera housing, melting into blurred, tinted
/// glass toward the lower edge ("Dynamic Glass"), or all glass, or plain black.
struct DynamicGlassShellBackdrop: View {
  let style: IslandSurfaceStyle
  let level: Double
  let tinted: Bool
  let expanded: Bool
  /// Height of the band that stays black, measured from the top edge.
  let solidHeight: CGFloat
  var clarity: Double = 0.5
  /// Pale frosted glass for macOS Light mode.
  var light = false
  var windowTint: Color?
  /// False when the island draws the AppKit material itself, outside its clip (`IslandShellGlass`);
  /// this view then draws the veil, the melt and the black, and the black follows the shell spring.
  var drawsMaterial = true
  /// The open island has settled (its content is showing): the frosted material is up. While the
  /// shell moves the material is down and the veil alone tints the wallpaper, because the window
  /// server's blur region lags a moving mask by several frames and showed as a panel of the wrong size.
  var settled = true
  /// Keeps the blur mounted through the close, under the black, instead of only while open.
  @State private var blurHeld = false
  @State private var blurRelease: Task<Void, Never>?

  /// Clear Liquid Glass under the veil: Liquid Glass style always (as before), Dynamic Glass where
  /// macOS 26 has it. Older systems and Light mode keep the frosted material and its veil.
  private var liquidShell: Bool {
    style == .liquidGlass || (!light && GlassSupport.hasLiquidGlass)
  }

  /// The close spring has settled well within this; the blur leaves once the black has hidden it.
  static let blurHoldAfterClose: Duration = .milliseconds(600)

  /// The island's frost falls off faster than the clarity slider's straight line, so mid-range
  /// settings already read as the reference's clear glass: frost 0.5·(1 − clarity)², i.e. 0.125 at
  /// the default clarity and none at full clarity. The veil's readability floor is computed for
  /// this clarity, so text contrast still holds on a white wallpaper.
  static func shellClarity(_ clarity: Double) -> Double {
    let fog = 1 - min(1, max(0, clarity))
    return 1 - 0.5 * fog * fog
  }

  /// The reference's glass darkens what shows through by ~62% ((12, 13, 77) over (12, 18, 205)).
  /// Filmed over the same blue, this floor gives (16, 14, 77) over (17, 11, 201). Clear, untinted
  /// settings otherwise let ~70% of the wallpaper through: a light blue sheet, not dark glass.
  static let referenceVeil = 0.62

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .top) {
        if style.usesGlass {
          // The blur is never swapped out mid-transition. Removed while the island closed, it froze
          // at the open outline and trailed the shrinking shell as a translucent slab; faded in on
          // open, the shell was see-through. It joins at the start of the open and leaves only
          // after the close, both times beneath the black.
          if expanded || blurHeld {
            // Both glass styles are clear Liquid Glass (macOS 26) under a dark veil, as in the
            // reference: the wallpaper keeps its colour, darkened (its edge lensing is not matched). The frosted
            // HUD material turned every wallpaper grey. Light mode keeps its pale frost.
            let clear = liquidShell && !light
            IslandBackdropBlur(liquid: liquidShell, tinted: tinted, clarity: clear ? Self.shellClarity(clarity) : clarity,
                               light: light, veilFloor: clear ? Self.referenceVeil : 0,
                               part: drawsMaterial ? .all : .veil, bare: clear && !drawsMaterial && !settled)
          }
          if let windowTint {
            windowTint.opacity(0.28).blendMode(.plusLighter).opacity(expanded ? 1 : 0)
          }
          LinearGradient(
            gradient: DynamicGlassMelt(
              style: style, height: proxy.size.height, solidHeight: solidHeight, level: level,
              lightness: light ? 1 : 0
            ).gradient,
            startPoint: .top, endPoint: .bottom)
          // Closed, the island is solid black like the hardware notch. Over the glass, so the shell
          // is never see-through: it thins out as the island opens and goes black at once on close,
          // because the AppKit blur only covers the closed frame while the shell shrinks around it.
          // The fade is scoped to opacity: on the whole view it also drove the frame, so the black
          // snapped to the pill's size as a square-cornered slab inside the closing shell. Closing
          // has no fade: any see-through frame shows the blur already shrunk to the closed size.
          if drawsMaterial {
            Color.black
              .animation(expanded ? .easeInOut(duration: 0.3) : nil) {
                $0.opacity(expanded ? 0 : 1)
              }
          } else {
            // The material outside the clip covers the shell's in-flight outline on every frame, so
            // the glass can stay glass while the island shrinks: the black only closes over it at
            // the end of the close (and leaves at the start of the open), on the shell's own spring.
            Color.black.modifier(ShellGlassVeil(progress: expanded ? 1 : 0))
          }
        } else {
          Color.black
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onChange(of: expanded, initial: true) { _, open in holdBlur(open) }
  }

  private func holdBlur(_ open: Bool) {
    blurRelease?.cancel()
    guard !open else {
      blurHeld = true
      return
    }
    blurRelease = Task { @MainActor in
      try? await Task.sleep(for: Self.blurHoldAfterClose)
      guard !Task.isCancelled else { return }
      blurHeld = false
    }
  }
}

/// The small floating surfaces around the island (navigation capsule, back buttons): mostly black
/// glass with a hairline rim, so they read as pieces of the same shell.
struct DynamicGlassCapsuleSurface<S: Shape>: View {
  let shape: S
  var glass = true

  var body: some View {
    if glass {
      // Real Liquid Glass on macOS 26 (an AppKit material before), with the capsule's dark tint.
      GlassSurface(role: .capsule, shape: shape)
    } else {
      Color.black
        .clipShape(shape)
        .overlay { shape.stroke(.white.opacity(0.1), lineWidth: 0.75) }
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}

/// Blurred backdrop: the live desktop through the window server, or a wallpaper snapshot in renders.
struct IslandBackdropBlur: View {
  var liquid = false
  var tinted = true
  var clarity = 0.5
  var light = false
  /// The darkest the wallpaper may show through: the island's clear glass keeps the reference's depth.
  var veilFloor = 0.0
  /// The material and the veil can be drawn apart: the island keeps its AppKit material outside its
  /// clip (masked to the shell's in-flight outline) and the veil inside it.
  var part: Part = .all
  enum Part { case all, material, veil }
  /// No material under the veil: the wallpaper shows through unblurred, only darkened (the island's
  /// clear glass). The readability floor is then computed for an unfiltered backdrop.
  var bare = false
  @Environment(\.islandBackdropSnapshot) private var snapshot
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let density = GlassClarity(clarity)
    ZStack {
      if part != .veil {
        if let snapshot {
          SnapshotBlur(snapshot: snapshot, radius: density.blurRadius(base: liquid ? 14 : 26))
        } else if liquid {
          LiquidGlassMaterial(clarity: clarity)
        } else {
          IslandGlassMaterial(light: light)
        }
      }
      // Tinted glass darkens what shows through; clear glass lets the wallpaper colour lead.
      // Light glass swaps the black veil for a pale one, keeping white text legible.
      if part != .material {
        if light {
          Color(white: 0.34).opacity(density.veilOpacity(tinted: tinted) + 0.14)
        } else {
          Color.black.opacity(darkVeil)
        }
      }
    }
  }

  /// The clarity-scaled tint, never lighter than `GlassStyle`'s readability floor for this glass.
  private var darkVeil: Double {
    let prefs = GlassPreferences(tinted: tinted, clarity: clarity, increaseContrast: contrast == .increased)
    let gray = bare ? 1 : prefs.materialGray(for: .shell, liquid: liquid && snapshot == nil && GlassSupport.hasLiquidGlass)
    return max(veilFloor, prefs.veil(for: .shell, materialGray: gray))
  }
}

/// Draws the snapshot wallpaper under this view's position on the render canvas, blurred.
struct SnapshotBlur: View {
  let snapshot: IslandBackdropSnapshot
  let radius: CGFloat

  var body: some View {
    GeometryReader { proxy in
      let frame = proxy.frame(in: .named(IslandBackdropSnapshot.coordinateSpace))
      Image(nsImage: snapshot.image).resizable()
        .frame(width: snapshot.canvasSize.width, height: snapshot.canvasSize.height)
        .blur(radius: radius, opaque: true)
        .saturation(1.25)
        .offset(x: -frame.minX, y: -frame.minY)
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        .clipped()
    }
  }
}

/// macOS 26's Liquid Glass where available, the frosted HUD material elsewhere. A
/// frosted material lies over the clear glass, thinning to nothing at full clarity.
struct LiquidGlassMaterial: NSViewRepresentable {
  var clarity = 0.5
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.shellGlassMask) private var shellMask
  @Environment(\.glassBlendsWithinWindow) private var withinWindow

  func makeNSView(context: Context) -> ShellMaskedHost {
    if #available(macOS 26.0, *), !reduceTransparency {
      return LiquidShellHost(frostAlpha: GlassPreferences(clarity: clarity).frost)
    }
    return GlassBackdropView(reduceTransparency: reduceTransparency)
  }

  func updateNSView(_ view: ShellMaskedHost, context: Context) {
    (view as? GlassBackdropView)?.setReduceTransparency(reduceTransparency)
    (view as? GlassBackdropView)?.setWithinWindow(withinWindow)
    if let liquid = view as? LiquidShellHost {
      liquid.frost.alphaValue = GlassPreferences(clarity: clarity).frost
      liquid.frost.blendingMode = withinWindow ? .withinWindow : .behindWindow
    }
    view.shellMask = shellMask
  }
}

/// Clear Liquid Glass with a frost material over it, both cut to the shell's outline.
private final class LiquidShellHost: ShellMaskedHost {
  let frost = NSVisualEffectView()

  @available(macOS 26.0, *)
  init(frostAlpha: Double) {
    super.init(frame: .zero)
    frost.alphaValue = frostAlpha
    let glass = NSGlassEffectView()
    glass.style = .clear
    glass.cornerRadius = 0
    frost.material = GlassTokens.of(.shell).material
    frost.blendingMode = .behindWindow
    frost.state = .active
    frost.appearance = NSAppearance(named: .darkAqua)
    for view in [glass, frost] as [NSView] {
      view.frame = bounds
      view.autoresizingMask = [.width, .height]
      addSubview(view)
    }
    setAccessibilityElement(false)
  }

  required init?(coder: NSCoder) { nil }
}

/// The black over the island's glass, on the shell's own transaction: see `IslandMorphTiming.glassShows`.
struct ShellGlassVeil: ViewModifier, Animatable {
  var progress: CGFloat

  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  func body(content: Content) -> some View {
    content.opacity(1 - IslandMorphTiming.ramp(progress, IslandMorphTiming.glassShows))
  }
}

/// The island's AppKit glass material, drawn outside the shell's clip at a fixed canvas size and
/// masked to the shell's in-flight outline on every frame (`ShellGlassMasking`). Inside the clip,
/// AppKit views snap to their final frame and are clipped with the final shape, so on close the glass
/// shrank to the closed size at once and had to be hidden under black for the whole close.
struct IslandShellGlass: View {
  let style: IslandSurfaceStyle
  let tinted: Bool
  let clarity: Double
  let light: Bool
  let expanded: Bool
  let canvas: CGSize
  let mask: ShellGlassMask
  /// See `DynamicGlassShellBackdrop.settled`: the material shows only once the island has settled.
  var settled = true
  @State private var held = false
  @State private var release: Task<Void, Never>?

  private var liquid: Bool { style == .liquidGlass || (!light && GlassSupport.hasLiquidGlass) }

  var body: some View {
    ZStack {
      // Liquid Glass, shown only once the island has settled (`settled`): at rest it blurs what is
      // behind (filmed over a page of text, which no longer competes with the card) and keeps its
      // colour. While the mask moves, its blur region lags by several frames and showed as a panel.
      if style.usesGlass && (expanded || held) {
        let clear = liquid && !light
        IslandBackdropBlur(liquid: liquid, tinted: tinted,
                           clarity: clear ? DynamicGlassShellBackdrop.shellClarity(clarity) : clarity,
                           light: light, part: .material)
      }
    }
    .frame(width: canvas.width, height: canvas.height, alignment: .top)
    .modifier(ShellGlassMasking(mask: mask))
    // Fades in with the content; goes at once when it does (that change carries no animation).
    .opacity(settled ? 1 : 0)
    .animation(settled ? .easeOut(duration: 0.15) : nil, value: settled)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onChange(of: expanded, initial: true) { _, open in
      release?.cancel()
      guard !open else {
        held = true
        return
      }
      release = Task { @MainActor in
        try? await Task.sleep(for: DynamicGlassShellBackdrop.blurHoldAfterClose)
        guard !Task.isCancelled else { return }
        held = false
      }
    }
  }
}
