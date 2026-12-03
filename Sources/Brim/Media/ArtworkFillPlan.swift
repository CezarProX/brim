import CoreGraphics

/// How a cover covers a canvas: sharp wherever it reaches, and a blurred extension of itself beyond
/// that, so there are no bars. Coordinates are top-left origin (SwiftUI), in points.
struct ArtworkFillPlan: Equatable {
    enum Mode: Equatable {
        /// The cover fills the region; a little of it is cropped.
        case fill
        /// The cover is fitted to the region's height; the blur extends it left and right.
        case extendSides
        /// The cover is fitted to the region's width; the blur extends it above and below.
        case extendVertical
    }

    enum Anchor: Equatable { case center, leading, top }

    /// Per-edge width of the fade from sharp cover to blur. Zero where the sharp part meets the canvas edge.
    struct Feather: Equatable {
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        static let none = Feather()
    }

    let mode: Mode
    /// Where the whole cover is drawn; may overflow the region when filling.
    let imageRect: CGRect
    /// The part of the cover that is drawn sharp: `imageRect` clipped to the region.
    let sharpRect: CGRect
    let feather: Feather

    /// The most of the cover a fill may crop (by area) before the cover is fitted and extended instead.
    static let maxCrop: CGFloat = 0.15
    /// Feather width as a share of the sharp part's size across that edge.
    static let featherFraction: CGFloat = 0.16

    static func plan(artwork: CGSize, canvas: CGSize, region: CGRect? = nil, anchor: Anchor = .center,
                     maxCrop: CGFloat = maxCrop, featherFraction: CGFloat = featherFraction) -> ArtworkFillPlan {
        let bounds = CGRect(origin: .zero, size: canvas)
        let area = (region ?? bounds).intersection(bounds)
        guard valid(artwork), valid(canvas), !area.isNull, area.width > 0, area.height > 0 else {
            let rect = area.isNull ? bounds : area
            return ArtworkFillPlan(mode: .fill, imageRect: rect, sharpRect: rect, feather: .none)
        }
        let fillScale = max(area.width / artwork.width, area.height / artwork.height)
        let fitScale = min(area.width / artwork.width, area.height / artwork.height)
        let crop = 1 - (area.width * area.height) / (artwork.width * artwork.height * fillScale * fillScale)

        let mode: Mode
        let size: CGSize
        if crop <= max(0, maxCrop) + 0.000_1 {
            mode = .fill
            size = CGSize(width: artwork.width * fillScale, height: artwork.height * fillScale)
        } else {
            size = CGSize(width: artwork.width * fitScale, height: artwork.height * fitScale)
            mode = size.width < area.width - 0.5 ? .extendSides : .extendVertical
        }
        let imageRect = place(size, in: area, anchor: anchor)
        let sharp = imageRect.intersection(area)
        return ArtworkFillPlan(mode: mode, imageRect: imageRect, sharpRect: sharp,
                               feather: feather(for: sharp, canvas: bounds, fraction: featherFraction))
    }

    private static func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func place(_ size: CGSize, in area: CGRect, anchor: Anchor) -> CGRect {
        let centred = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        switch anchor {
        case .center: return CGRect(origin: centred, size: size)
        case .leading: return CGRect(origin: CGPoint(x: area.minX, y: centred.y), size: size)
        case .top: return CGRect(origin: CGPoint(x: centred.x, y: area.minY), size: size)
        }
    }

    /// Only edges inside the canvas fade; an edge on the canvas border has nothing to blend into.
    private static func feather(for sharp: CGRect, canvas: CGRect, fraction: CGFloat) -> Feather {
        guard !sharp.isNull, sharp.width > 0, sharp.height > 0 else { return .none }
        let f = max(0, fraction.isFinite ? fraction : 0)
        let across = min(sharp.width * f, sharp.width / 2)
        let down = min(sharp.height * f, sharp.height / 2)
        let inside: CGFloat = 0.5
        return Feather(leading: sharp.minX > canvas.minX + inside ? across : 0,
                       trailing: sharp.maxX < canvas.maxX - inside ? across : 0,
                       top: sharp.minY > canvas.minY + inside ? down : 0,
                       bottom: sharp.maxY < canvas.maxY - inside ? down : 0)
    }
}

/// Gradient stops for one axis of the feather mask: transparent at a feathered edge, opaque inside,
/// eased (smoothstep) so the seam has no visible line.
enum FeatherRamp {
    struct Stop: Equatable {
        let location: CGFloat
        let opacity: CGFloat
    }

    static func stops(start: CGFloat, end: CGFloat, length: CGFloat, steps: Int = 6) -> [Stop] {
        guard length.isFinite, length > 0 else { return [Stop(location: 0, opacity: 1), Stop(location: 1, opacity: 1)] }
        let half = length / 2
        let lead = min(max(0, start.isFinite ? start : 0), half) / length
        let trail = min(max(0, end.isFinite ? end : 0), half) / length
        let count = max(2, steps)
        var result: [Stop] = []
        if lead > 0 {
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                result.append(Stop(location: lead * t, opacity: smooth(t)))
            }
        } else {
            result.append(Stop(location: 0, opacity: 1))
        }
        if trail > 0 {
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                result.append(Stop(location: 1 - trail + trail * t, opacity: smooth(1 - t)))
            }
        } else {
            result.append(Stop(location: 1, opacity: 1))
        }
        return result
    }

    private static func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
}
