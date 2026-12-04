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

  /// The veil in force: Clarity's, never lighter than the readability floor (and Increase Contrast)
  /// of `GlassPreferences` for the shell over this material.
  static func shellVeil(prefs: GlassPreferences, materialGray: Double) -> Double {
    max(veil(clarity: prefs.clarity), prefs.veil(for: .shell, materialGray: materialGray))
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

/// The hairline where the island's glass meets the wallpaper, over the system glass's own edge light.
/// Measured on the reference's frames: a lighter line at the top edge (about +40 levels over the
/// glass), fainter down the sides, catching light again along the bottom and its corners.
enum ShellRim {
  static let width: CGFloat = 1
  static let stops: [(location: CGFloat, opacity: Double)] = [(0, 0.22), (0.35, 0.06), (1, 0.2)]
  static var gradient: LinearGradient {
    LinearGradient(stops: stops.map { .init(color: .white.opacity($0.opacity), location: $0.location) },
                   startPoint: .top, endPoint: .bottom)
  }
}
