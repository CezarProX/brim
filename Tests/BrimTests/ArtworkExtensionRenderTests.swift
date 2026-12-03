import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Reads the pixels of `ArtworkExtensionView`: where the sharp cover meets its blurred extension there
/// is no step, the screen edges get no dark bar, and the blurred bitmap is built once and kept small.
/// Covers are generated smooth colour fields with a different colour at every edge, so a hard seam
/// would show as a jump between neighbouring pixels.
@MainActor
@Suite(.serialized)
struct ArtworkExtensionRenderTests {
  /// A 16:10 notched laptop screen (MacBook Pro 14" default scale) and the floating card.
  private let screen = CGSize(width: 1512, height: 982)
  private let card = LiquidPlayerPolicy.size(for: .expanded)

  @Test(arguments: [CGSize(width: 600, height: 600), CGSize(width: 600, height: 900), CGSize(width: 1050, height: 450)])
  func aCoverOnAWideScreenMeltsIntoItsExtension(art: CGSize) async throws {
    let bitmap = try await shoot(ArtworkExtensionView(image: smoothArt(art)), size: screen)
    let plan = ArtworkFillPlan.plan(artwork: art, canvas: screen)
    let step: CGFloat
    if plan.mode == .extendVertical {
      step = maxStep(bitmap, from: CGPoint(x: screen.width / 2, y: 2), to: CGPoint(x: screen.width / 2, y: screen.height - 3))
    } else {
      step = maxStep(bitmap, from: CGPoint(x: 2, y: screen.height * 0.4), to: CGPoint(x: screen.width - 3, y: screen.height * 0.4))
    }
    #expect(step < 0.05, "seam step \(step) for \(art)")
    for x in [CGFloat(2), screen.width - 3] {
      #expect(luminance(bitmap, CGPoint(x: x, y: screen.height * 0.4)) > 0.2, "no dark bar at x \(x)")
    }
  }

  @Test(arguments: [CGSize(width: 600, height: 600), CGSize(width: 1280, height: 720)])
  func theFloatingCardsCoverRunsDownIntoItsBlur(art: CGSize) async throws {
    let bitmap = try await shoot(ArtworkExtensionView(image: smoothArt(art), anchor: .top,
                                                      featherFraction: LiquidPlayerView.coverFeather), size: card)
    // From below the cover's own top rim (the card edge, not a seam) to the bottom of the card.
    let cover = ArtworkFillPlan.plan(artwork: art, canvas: card, anchor: .top).sharpRect
    let step = maxStep(bitmap, from: CGPoint(x: card.width * 0.3, y: cover.minY + cover.height * 0.2),
                       to: CGPoint(x: card.width * 0.3, y: card.height - 3))
    #expect(step < 0.05, "seam step \(step)")
    #expect(luminance(bitmap, CGPoint(x: card.width / 2, y: card.height - 4)) > 0.2, "the bottom is the cover's colour, not black")
  }

  /// The control: with the feather off, the same measurement does see the seam, so the tests above
  /// cannot pass just because the cover and its blur happen to match.
  @Test func withoutTheFeatherTheSeamIsVisible() async throws {
    let view = ArtworkExtensionView(image: smoothArt(CGSize(width: 600, height: 600)), featherFraction: 0)
    let bitmap = try await shoot(view, size: screen)
    let step = maxStep(bitmap, from: CGPoint(x: 2, y: screen.height * 0.4), to: CGPoint(x: screen.width - 3, y: screen.height * 0.4))
    #expect(step > 0.08, "hard seam step \(step)")
  }

  /// The Mini strip: a small cover at the left of a long canvas. The blur must reach the far end,
  /// not leave it transparent (seen as a black right half before the mirror count followed the gap).
  @Test func aSmallCoverStillFillsAWideCanvas() throws {
    let art = smoothArt(CGSize(width: 600, height: 600))
    let image = try #require(ArtworkExtensionImage.image(for: art, canvas: CGSize(width: 320, height: 64),
                                                         imageRect: CGRect(x: 0, y: 0, width: 58, height: 58)))
    let bitmap = NSBitmapImageRep(cgImage: image)
    for x in [bitmap.pixelsWide - 1, bitmap.pixelsWide / 2] {
      let alpha = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0
      #expect(alpha > 0.95, "opaque at x \(x)")
    }
    #expect(ArtworkExtensionImage.reach(0, 58, length: 320, step: 58) == 6)
    #expect(ArtworkExtensionImage.reach(0, 10, length: 10, step: 10) == 1)
    #expect(ArtworkExtensionImage.reach(0, 1, length: 1_000_000, step: 1) == 24, "capped")
  }

  @Test func theBlurredBitmapIsBuiltOncePerCoverAndSize() throws {
    ArtworkExtensionImage.purge()
    let art = smoothArt(CGSize(width: 600, height: 600))
    let plan = ArtworkFillPlan.plan(artwork: art.size, canvas: screen)
    let before = ArtworkExtensionImage.builds
    let first = ArtworkExtensionImage.image(for: art, canvas: screen, imageRect: plan.imageRect)
    let second = ArtworkExtensionImage.image(for: art, canvas: screen, imageRect: plan.imageRect)
    #expect(first != nil && first === second)
    #expect(ArtworkExtensionImage.builds == before + 1)
    let small = try #require(first)
    #expect(max(small.width, small.height) <= Int(ArtworkExtensionImage.longestSide) + 1, "built small, scaled up on the GPU")
    let other = smoothArt(CGSize(width: 600, height: 600))
    _ = ArtworkExtensionImage.image(for: other, canvas: screen, imageRect: plan.imageRect)
    #expect(ArtworkExtensionImage.builds == before + 2, "a different cover object is never served a cached bitmap")
  }

  // MARK: Helpers

  private func smoothArt(_ size: CGSize) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      NSGradient(colors: [NSColor(red: 0.95, green: 0.45, blue: 0.3, alpha: 1), NSColor(red: 0.3, green: 0.55, blue: 0.95, alpha: 1)])?
        .draw(in: rect, angle: 0)
      NSGradient(colors: [NSColor(red: 0.2, green: 0.8, blue: 0.5, alpha: 0.6), NSColor(red: 0.95, green: 0.85, blue: 0.3, alpha: 0)])?
        .draw(in: rect, angle: 90)
      // A light rim fading in over the last 12 % of every edge: the blur averages it away, so a seam
      // without a feather shows as a jump from rim to blur.
      let rim = min(rect.width, rect.height) * 0.12
      let glow = NSGradient(colors: [NSColor(white: 1, alpha: 0.85), NSColor(white: 1, alpha: 0)])
      glow?.draw(in: CGRect(x: 0, y: 0, width: rim, height: rect.height), angle: 0)
      glow?.draw(in: CGRect(x: rect.width - rim, y: 0, width: rim, height: rect.height), angle: 180)
      glow?.draw(in: CGRect(x: 0, y: 0, width: rect.width, height: rim), angle: 90)
      glow?.draw(in: CGRect(x: 0, y: rect.height - rim, width: rect.width, height: rim), angle: 270)
      return true
    }
  }

  private func shoot<V: View>(_ view: V, size: CGSize) async throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(300))
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return bitmap
  }

  private func rgb(_ bitmap: NSBitmapImageRep, _ point: CGPoint) -> (CGFloat, CGFloat, CGFloat) {
    let scale = CGFloat(bitmap.pixelsWide) / max(1, bitmap.size.width)
    let x = min(bitmap.pixelsWide - 1, max(0, Int(point.x * scale)))
    let y = min(bitmap.pixelsHigh - 1, max(0, Int(point.y * scale)))
    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return (0, 0, 0) }
    return (c.redComponent, c.greenComponent, c.blueComponent)
  }

  private func luminance(_ bitmap: NSBitmapImageRep, _ point: CGPoint) -> CGFloat {
    let (r, g, b) = rgb(bitmap, point)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }

  /// The largest colour jump between neighbouring samples one point apart along a line.
  private func maxStep(_ bitmap: NSBitmapImageRep, from start: CGPoint, to end: CGPoint) -> CGFloat {
    let count = Int(hypot(end.x - start.x, end.y - start.y))
    guard count > 1 else { return 0 }
    var previous = rgb(bitmap, start)
    var worst: CGFloat = 0
    for i in 1...count {
      let t = CGFloat(i) / CGFloat(count)
      let current = rgb(bitmap, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
      worst = max(worst, abs(current.0 - previous.0), abs(current.1 - previous.1), abs(current.2 - previous.2))
      previous = current
    }
    return worst
  }
}
