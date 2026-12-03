import SwiftUI

/// A cover that fills its container: sharp where it reaches, and where it does not, a blurred extension
/// of the same cover, the two joined by a feathered mask so there is no bar and no hard edge.
/// Sized from the container it is given, never from a fixed panel size.
struct ArtworkExtensionView: View {
    let image: NSImage?
    var anchor: ArtworkFillPlan.Anchor = .center
    /// The part of the container the sharp cover should live in (nil = all of it).
    var region: (CGSize) -> CGRect? = { _ in nil }
    var maxCrop: CGFloat = ArtworkFillPlan.maxCrop
    var featherFraction: CGFloat = ArtworkFillPlan.featherFraction
    /// Shown when there is no cover.
    var fallback: Color = Color(red: 0.16, green: 0.16, blue: 0.2)
    /// false draws only the blurred cover (behind a list or lyrics).
    var showsSharp = true

    /// The blurred bitmap is built for the container rounded up to this step and drawn from the top
    /// left, so a window being resized reuses one bitmap instead of building one per frame.
    static let bitmapStep: CGFloat = 64

    var body: some View {
        GeometryReader { proxy in
            let canvas = proxy.size
            if let image, image.size.width > 0, image.size.height > 0 {
                let plan = ArtworkFillPlan.plan(artwork: image.size, canvas: canvas, region: region(canvas),
                                                anchor: anchor, maxCrop: maxCrop, featherFraction: featherFraction)
                ZStack(alignment: .topLeading) {
                    if !showsSharp || plan.feather != .none || plan.sharpRect.size != canvas {
                        backdrop(image, canvas: canvas, plan: plan)
                    }
                    if showsSharp { sharp(image, plan: plan) }
                }
                .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
            } else {
                LinearGradient(colors: [fallback, fallback.opacity(0.55), .black], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func backdrop(_ image: NSImage, canvas: CGSize, plan: ArtworkFillPlan) -> some View {
        let step = Self.bitmapStep
        let bucket = CGSize(width: (canvas.width / step).rounded(.up) * step, height: (canvas.height / step).rounded(.up) * step)
        if let blurred = ArtworkExtensionImage.image(for: image, canvas: bucket, imageRect: plan.imageRect) {
            Image(decorative: blurred, scale: 1).resizable().interpolation(.high)
                .frame(width: bucket.width, height: bucket.height)
                .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
                .clipped()
        } else {
            fallback.frame(width: canvas.width, height: canvas.height)
        }
    }

    private func sharp(_ image: NSImage, plan: ArtworkFillPlan) -> some View {
        let sharp = plan.sharpRect
        return Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: plan.imageRect.width, height: plan.imageRect.height)
            .offset(x: plan.imageRect.minX - sharp.minX, y: plan.imageRect.minY - sharp.minY)
            .frame(width: sharp.width, height: sharp.height, alignment: .topLeading)
            .clipped()
            .mask { FeatherMask(feather: plan.feather, size: sharp.size) }
            .offset(x: sharp.minX, y: sharp.minY)
    }
}

/// Opaque inside, eased to transparent across each feathered edge (horizontal ramp times vertical ramp).
struct FeatherMask: View {
    let feather: ArtworkFillPlan.Feather
    let size: CGSize

    var body: some View {
        if feather == .none {
            Rectangle()
        } else {
            gradient(FeatherRamp.stops(start: feather.leading, end: feather.trailing, length: size.width),
                     from: .leading, to: .trailing)
                .mask {
                    gradient(FeatherRamp.stops(start: feather.top, end: feather.bottom, length: size.height),
                             from: .top, to: .bottom)
                }
        }
    }

    private func gradient(_ stops: [FeatherRamp.Stop], from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        LinearGradient(stops: stops.map { Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location) },
                       startPoint: start, endPoint: end)
    }
}
