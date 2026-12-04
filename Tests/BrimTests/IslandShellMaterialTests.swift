import CoreGraphics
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

  /// Dynamic Glass at full level is the reference's measured curve: black to half the card's height,
  /// then an eased fade to 30% black at the bottom edge (0.69 at three quarters, 0.30 from 0.97).
  @Test func dynamicGlassMeltMatchesTheReference() {
    let melt = DynamicGlassMelt(style: .dynamicGlass, height: 300, solidHeight: 38, level: 1)
    func black(at f: CGFloat) -> Double {
      let stops = melt.stops
      guard let upper = stops.firstIndex(where: { $0.location >= f }) else { return stops.last?.blackOpacity ?? 0 }
      guard upper > 0 else { return stops[0].blackOpacity }
      let (a, b) = (stops[upper - 1], stops[upper])
      let t = Double((f - a.location) / max(0.0001, b.location - a.location))
      return a.blackOpacity + (b.blackOpacity - a.blackOpacity) * t
    }
    #expect(black(at: 0.45) == 1)
    #expect(abs(black(at: 0.5) - 1) < 0.01)
    #expect(abs(black(at: 0.75) - 0.69) < 0.05)
    #expect(abs(black(at: 0.85) - 0.50) < 0.06)
    #expect(abs(black(at: 1) - 0.30) < 0.01)
  }

  /// With the melt already darkening the bottom, the uniform veil only adds what readability on a
  /// white wallpaper still needs there: text over the bottom band keeps its contrast promise.
  @Test func dynamicGlassVeilCountsTheMelt() {
    for tinted in [true, false] {
      let prefs = GlassPreferences(tinted: tinted, clarity: 0.59)
      let gray = GlassMaterialGray.liquidClear
      let veil = ShellMaterialPolicy.shellVeil(prefs: prefs, materialGray: gray, style: .dynamicGlass, meltBottom: 0.3)
      let total = 1 - (1 - veil) * (1 - 0.3)
      let primary = GlassContrast.worstCase(veil: total, materialGray: gray, textOpacity: GlassContrast.primaryText)
      #expect(primary >= (tinted ? GlassContrast.aa : GlassContrast.large) - 0.01)
      // Lighter than stacking the liquid style's full veil on the melt.
      #expect(veil < ShellMaterialPolicy.shellVeil(prefs: prefs, materialGray: gray))
    }
  }
}
