import SwiftUI

/// What the open island's shell is drawn with.
enum ShellMaterialKind: Equatable {
  /// macOS 26+ Liquid Glass (`glassEffect`), shaped by the shell's own outline.
  case systemGlass
  /// The frosted AppKit material (`NSVisualEffectView`), before Liquid Glass.
  case frosted
  /// A solid fill: Reduce Transparency.
  case solid
}

/// Pure rules for the shell's material, so they can be tested without rendering.
enum ShellMaterialPolicy {
  static func kind(hasLiquidGlass: Bool, reduceTransparency: Bool) -> ShellMaterialKind {
    if reduceTransparency { return .solid }
    return hasLiquidGlass ? .systemGlass : .frosted
  }

  /// Whether the material may show while the shell opens, closes or morphs. Filmed under a moving
  /// outline, system glass followed it on every frame; a behind-window `NSVisualEffectView` lagged
  /// several frames (the wrong-sized panel inside the island) and stalled the display link.
  static func showsInMotion(_ kind: ShellMaterialKind) -> Bool {
    kind != .frosted
  }

  /// The dark veil over clear glass, from Settings' Clarity: the reference's depth (0.62 over the
  /// blue, (12, 13, 77) against (12, 18, 205)) at clarity ≈ 0.59, near-black at 0, lighter at 1.
  static func veil(clarity: Double) -> Double {
    let c = min(1, max(0, clarity))
    return 0.85 - 0.4 * c
  }

  /// The reference's uniform plate over clear glass (Liquid Glass finish).
  static let referenceVeil = 0.62

  /// The uniform veil a glass style asks for. Dynamic Glass gets its depth from the melt (the
  /// reference: black to half height, 30% black at the bottom edge), so only Clarity below the
  /// reference's setting adds a plate on top of it.
  static func styleVeil(_ style: IslandSurfaceStyle, clarity: Double) -> Double {
    style == .dynamicGlass ? max(0, veil(clarity: clarity) - referenceVeil) : veil(clarity: clarity)
  }

  /// The veil in force: the style's, never lighter than the readability floor (and Increase
  /// Contrast) of `GlassPreferences` for the shell over this material. Where the melt already
  /// darkens the bottom edge by `meltBottom`, the floor only asks for the rest.
  static func shellVeil(prefs: GlassPreferences, materialGray: Double, style: IslandSurfaceStyle = .liquidGlass,
                        meltBottom: Double = 0) -> Double {
    let floor = prefs.veil(for: .shell, materialGray: materialGray)
    let melt = min(0.99, max(0, meltBottom))
    let needed = 1 - (1 - floor) / (1 - melt)
    return max(styleVeil(style, clarity: prefs.clarity), needed, 0)
  }
}

/// The island's Liquid Glass, outside the shell's clip and shaped by the shell's outline, so the
/// system draws its blur, refraction and edge light along the real edge on every frame. Its size and
/// shape come from the in-flight outline (`ShellGlassMasking`, on an ancestor that is always mounted):
/// a glass view inserted when the island opens would otherwise land at the open size at once, a
/// blurred panel ahead of the growing shell.
struct ShellSystemGlass: View {
  let canvas: CGSize
  @Environment(\.shellGlassMask) private var mask

  var body: some View {
    if #available(macOS 26.0, *), let mask {
      Color.clear
        .frame(width: mask.size.width, height: mask.size.height)
        .glassEffect(
          .clear,
          in: NotchSurfaceShape(expansion: mask.expansion, floating: mask.floating, closedHeight: mask.closedHeight))
        .frame(width: canvas.width, height: canvas.height, alignment: .top)
    }
  }
}

/// The light where the island's glass meets the wallpaper, measured on the reference's frames: a
/// lower lip, not a ring. A 0.5 pt line at about 45% white along the bottom edge, with a soft 4 pt
/// ramp above it, carried round the lower corners and gone a third of the way up the sides; nothing
/// on the top edge or the upper sides.
enum ShellRim {
  /// The line: 1 pt stroked on the outline and clipped to it, so 0.5 pt shows inside.
  static let line: [(location: CGFloat, opacity: Double)] = [(0, 0), (0.62, 0), (0.85, 0.2), (1, 0.45)]
  /// The ramp above the line: 8 pt stroked and clipped, so 4 pt inside.
  static let ramp: [(location: CGFloat, opacity: Double)] = [(0, 0), (0.7, 0), (1, 0.1)]

  static func gradient(_ stops: [(location: CGFloat, opacity: Double)]) -> LinearGradient {
    LinearGradient(stops: stops.map { .init(color: .white.opacity($0.opacity), location: $0.location) },
                   startPoint: .top, endPoint: .bottom)
  }
}

struct ShellRimView<S: Shape>: View {
  let shape: S

  var body: some View {
    ZStack {
      shape.stroke(ShellRim.gradient(ShellRim.ramp), lineWidth: 8)
      shape.stroke(ShellRim.gradient(ShellRim.line), lineWidth: 1)
    }
    .clipShape(shape)
    // Rendered on the GPU: the shape changes size on every frame of a transition, and a gradient
    // stroke drawn by Core Graphics was repainted on the main thread's CPU each time.
    .drawingGroup()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
