import Testing

@testable import Brim

/// Which material the open island's shell is drawn with, and how dark its veil is.
@Suite struct IslandShellMaterialTests {
  /// System Liquid Glass where macOS has it, a solid fill under Reduce Transparency (on any system),
  /// the frosted AppKit material only before Liquid Glass.
  @Test func picksTheMaterialFromTheSystem() {
    #expect(ShellMaterialPolicy.kind(hasLiquidGlass: true, reduceTransparency: false) == .systemGlass)
    #expect(ShellMaterialPolicy.kind(hasLiquidGlass: false, reduceTransparency: false) == .frosted)
    #expect(ShellMaterialPolicy.kind(hasLiquidGlass: true, reduceTransparency: true) == .solid)
    #expect(ShellMaterialPolicy.kind(hasLiquidGlass: false, reduceTransparency: true) == .solid)
  }

  /// Filmed under a moving mask, system glass follows the outline on every frame; the frosted AppKit
  /// material (a behind-window NSVisualEffectView) lagged by several frames and stalled the display
  /// link, so it only shows once the island has settled. A solid fill has nothing to lag.
  @Test func onlySystemGlassAndSolidShowWhileTheShellMoves() {
    #expect(ShellMaterialPolicy.showsInMotion(.systemGlass))
    #expect(ShellMaterialPolicy.showsInMotion(.solid))
    #expect(!ShellMaterialPolicy.showsInMotion(.frosted))
  }

  /// Clarity drives the veil: the reference's depth (0.62) at the development Mac's 0.59, darker
  /// toward 0, lighter toward 1; monotonic and clamped.
  @Test func clarityMovesTheVeil() {
    #expect(abs(ShellMaterialPolicy.veil(clarity: 0.59) - 0.62) < 0.01)
    #expect(ShellMaterialPolicy.veil(clarity: 0) > 0.8)
    #expect(ShellMaterialPolicy.veil(clarity: 1) < 0.5)
    #expect(ShellMaterialPolicy.veil(clarity: -3) == ShellMaterialPolicy.veil(clarity: 0))
    #expect(ShellMaterialPolicy.veil(clarity: 4) == ShellMaterialPolicy.veil(clarity: 1))
    for c in stride(from: 0.0, to: 1.0, by: 0.1) {
      #expect(ShellMaterialPolicy.veil(clarity: c) > ShellMaterialPolicy.veil(clarity: c + 0.1))
    }
  }

  /// Whatever the clarity, the veil never drops below the readability floor of the glass in force,
  /// so white text stays legible over a white wallpaper.
  @Test func veilKeepsTextReadableOnWhite() {
    for tinted in [true, false] {
      for c in stride(from: 0.0, through: 1.0, by: 0.1) {
        let prefs = GlassPreferences(tinted: tinted, clarity: c)
        let gray = GlassMaterialGray.liquidClear
        let veil = ShellMaterialPolicy.shellVeil(prefs: prefs, materialGray: gray)
        let primary = GlassContrast.worstCase(veil: veil, materialGray: gray, textOpacity: GlassContrast.primaryText)
        #expect(primary >= (tinted ? GlassContrast.aa : GlassContrast.large) - 0.01, "tinted \(tinted) clarity \(c)")
        #expect(veil >= ShellMaterialPolicy.veil(clarity: c) - 0.0001)
      }
    }
  }
}
