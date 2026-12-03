import CoreGraphics
import Testing

@testable import Brim

/// The fill-or-extend decision for the full-screen player and the floating card, and the feather mask.
struct ArtworkFillPlanTests {
  private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
  }

  /// A 16:10 notched laptop screen (MacBook Air 13" at its default scale).
  private let screen = CGSize(width: 1470, height: 956)

  @Test func aSquareCoverOnAWideScreenIsFittedToTheHeightAndExtendedSideways() {
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 600, height: 600), canvas: screen)
    #expect(plan.mode == .extendSides)
    #expect(abs(plan.imageRect.height - screen.height) < 0.01)
    #expect(abs(plan.imageRect.width - screen.height) < 0.01)
    #expect(abs(plan.imageRect.midX - screen.width / 2) < 0.01, "centred")
    #expect(plan.sharpRect == plan.imageRect, "nothing cropped")
    #expect(plan.feather.leading > 0 && plan.feather.trailing > 0, "both side seams fade into the blur")
    #expect(plan.feather.top == 0 && plan.feather.bottom == 0, "edges on the screen border do not fade")
  }

  @Test func aCoverCloseToTheScreenShapeFillsItEdgeToEdge() {
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 1600, height: 1000), canvas: screen)
    #expect(plan.mode == .fill)
    #expect(close(plan.sharpRect, CGRect(origin: .zero, size: screen)))
    #expect(plan.feather == .none)
    #expect(plan.imageRect.width >= screen.width && plan.imageRect.height >= screen.height)
  }

  @Test func aPortraitCoverIsFittedToTheHeight() {
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 1000, height: 1500), canvas: screen)
    #expect(plan.mode == .extendSides)
    #expect(abs(plan.imageRect.height - screen.height) < 0.01)
    #expect(plan.imageRect.width < screen.width / 2)
  }

  @Test func aVeryWideCoverIsFittedToTheWidthAndExtendedAboveAndBelow() {
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 2100, height: 900), canvas: screen)
    #expect(plan.mode == .extendVertical)
    #expect(abs(plan.imageRect.width - screen.width) < 0.01)
    #expect(plan.feather.top > 0 && plan.feather.bottom > 0)
    #expect(plan.feather.leading == 0 && plan.feather.trailing == 0)
  }

  @Test func theCropThresholdDecidesBetweenFillAndExtend() {
    // 16:10 screen, 3:2 cover: fill crops 1 - 1.5/1.6 ≈ 6 % → fill.
    #expect(ArtworkFillPlan.plan(artwork: CGSize(width: 1500, height: 1000), canvas: CGSize(width: 1600, height: 1000)).mode == .fill)
    // 4:3 cover crops ≈ 17 % → extend.
    #expect(ArtworkFillPlan.plan(artwork: CGSize(width: 1200, height: 900), canvas: CGSize(width: 1600, height: 1000)).mode == .extendSides)
    // A looser threshold accepts the same crop.
    #expect(ArtworkFillPlan.plan(artwork: CGSize(width: 1200, height: 900), canvas: CGSize(width: 1600, height: 1000), maxCrop: 0.3).mode == .fill)
  }

  @Test func splitModeAnchorsTheCoverOnTheLeftAndFeathersOnlyTowardsTheQueue() {
    let region = CGRect(x: 0, y: 0, width: screen.width * 0.65, height: screen.height)
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 600, height: 600), canvas: screen, region: region, anchor: .leading)
    #expect(plan.sharpRect.minX == 0)
    #expect(plan.sharpRect.maxX <= region.maxX + 0.01)
    #expect(plan.feather.leading == 0, "the left edge is the screen edge")
    #expect(plan.feather.trailing > 0)
    #expect(abs(plan.sharpRect.height - screen.height) < 0.01)
  }

  @Test func theFloatingCardKeepsTheCoverAtTheTopAndExtendsItDown() {
    let card = CGSize(width: 340, height: 610)
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 500, height: 500), canvas: card, anchor: .top)
    #expect(plan.mode == .extendVertical)
    #expect(close(plan.imageRect, CGRect(x: 0, y: 0, width: 340, height: 340)))
    #expect(plan.feather.bottom > 0 && plan.feather.top == 0)
    #expect(plan.feather.leading == 0 && plan.feather.trailing == 0)
  }

  @Test func badSizesFallBackToTheWholeRegionWithoutFeather() {
    for art in [CGSize.zero, CGSize(width: CGFloat.nan, height: 10), CGSize(width: -4, height: 10), CGSize(width: CGFloat.infinity, height: 1)] {
      let plan = ArtworkFillPlan.plan(artwork: art, canvas: screen)
      #expect(plan.sharpRect == CGRect(origin: .zero, size: screen))
      #expect(plan.feather == .none)
    }
    let empty = ArtworkFillPlan.plan(artwork: CGSize(width: 10, height: 10), canvas: .zero)
    #expect(empty.feather == .none)
  }

  @Test func featherNeverExceedsHalfTheSharpPart() {
    let plan = ArtworkFillPlan.plan(artwork: CGSize(width: 100, height: 100), canvas: screen, featherFraction: 3)
    #expect(plan.feather.leading <= plan.sharpRect.width / 2 + 0.001)
    #expect(plan.feather.trailing <= plan.sharpRect.width / 2 + 0.001)
  }

  @Test func featherStopsAreOrderedBoundedAndOpaqueInside() {
    for (start, end) in [(CGFloat(120), CGFloat(120)), (0, 80), (80, 0), (0, 0), (900, 900)] {
      let stops = FeatherRamp.stops(start: start, end: end, length: 600)
      #expect(stops.first?.location == 0 && stops.last?.location == 1)
      #expect(zip(stops, stops.dropFirst()).allSatisfy { $0.location <= $1.location }, "monotonic")
      #expect(stops.allSatisfy { (0...1).contains($0.location) && (0...1).contains($0.opacity) })
      #expect(stops.contains { $0.opacity == 1 }, "the middle is fully sharp")
      #expect((stops.first?.opacity == 0) == (start > 0))
      #expect((stops.last?.opacity == 0) == (end > 0))
    }
    #expect(FeatherRamp.stops(start: 10, end: 10, length: .nan).allSatisfy { $0.opacity == 1 })
  }
}
