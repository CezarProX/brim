import AppKit
import CoreImage

/// The blurred extension behind a cover: the cover placed where it is drawn sharp, mirrored copies
/// around it so colours run on past every edge, then blurred at low resolution. Built once per cover
/// and layout and cached, so nothing is live-blurred while the screen is up.
@MainActor
enum ArtworkExtensionImage {
    /// Longest side of the bitmap. The blur hides the low resolution; upscaling it is free on the GPU.
    static let longestSide: CGFloat = 192
    /// Blur radius as a share of the bitmap's longest side.
    static let blurShare: CGFloat = 0.045

    private struct Entry {
        let source: NSImage
        let key: Key
        let image: CGImage
    }

    private struct Key: Equatable {
        let canvas: CGSize
        let rect: CGRect
    }

    /// A few entries: the current cover in each floating-card size, plus the one before it.
    private static var entries: [Entry] = []
    private static let capacity = 6
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
                                                     .cacheIntermediates: false])
    /// Count of bitmaps actually built (test hook for the cache).
    private(set) static var builds = 0

    /// `imageRect` is where the whole cover is drawn on `canvas` (top-left origin, points).
    static func image(for source: NSImage, canvas: CGSize, imageRect: CGRect) -> CGImage? {
        guard canvas.width > 0, canvas.height > 0, canvas.width.isFinite, canvas.height.isFinite,
              imageRect.width > 0, imageRect.height > 0 else { return nil }
        let key = Key(canvas: rounded(canvas), rect: rounded(imageRect))
        // Held strongly, so a freed image's identity can never be mistaken for a new one.
        if let hit = entries.firstIndex(where: { $0.source === source && $0.key == key }) {
            let entry = entries.remove(at: hit)
            entries.insert(entry, at: 0)
            return entry.image
        }
        guard let built = build(source, canvas: canvas, imageRect: imageRect) else { return nil }
        builds += 1
        entries.insert(Entry(source: source, key: key, image: built), at: 0)
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
        return built
    }

    static func purge() { entries.removeAll() }

    private static func rounded(_ size: CGSize) -> CGSize { CGSize(width: size.width.rounded(), height: size.height.rounded()) }
    private static func rounded(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
    }

    /// How many tiles of `step` it takes to cover the gap on either side of a tile spanning `start...end`.
    static func reach(_ start: CGFloat, _ end: CGFloat, length: CGFloat, step: CGFloat) -> Int {
        guard step > 0.5, start.isFinite, end.isFinite, length.isFinite else { return 1 }
        let gap = max(start, length - end, 0)
        return min(24, Int((gap / step).rounded(.up)) + 1)
    }

    private static func build(_ source: NSImage, canvas: CGSize, imageRect: CGRect) -> CGImage? {
        guard let cover = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = longestSide / max(canvas.width, canvas.height)
        let width = max(1, Int((canvas.width * scale).rounded())), height = max(1, Int((canvas.height * scale).rounded()))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let draw = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw.interpolationQuality = .medium
        // CoreGraphics is bottom-left: flip the top-left rect.
        let tile = CGRect(x: imageRect.minX * scale, y: (canvas.height - imageRect.maxY) * scale,
                          width: imageRect.width * scale, height: imageRect.height * scale)
        // Enough mirrored copies to reach every edge of the bitmap, however small the cover is in it.
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let across = Self.reach(tile.minX, tile.maxX, length: bounds.width, step: tile.width)
        let down = Self.reach(tile.minY, tile.maxY, length: bounds.height, step: tile.height)
        for dy in -down...down {
            for dx in -across...across {
                let frame = tile.offsetBy(dx: CGFloat(dx) * tile.width, dy: CGFloat(dy) * tile.height)
                guard frame.intersects(bounds) else { continue }
                draw.saveGState()
                // Odd neighbours are mirrored, so every seam meets its own reflection.
                draw.translateBy(x: dx.isMultiple(of: 2) ? frame.minX : frame.maxX, y: dy.isMultiple(of: 2) ? frame.minY : frame.maxY)
                draw.scaleBy(x: dx.isMultiple(of: 2) ? 1 : -1, y: dy.isMultiple(of: 2) ? 1 : -1)
                draw.draw(cover, in: CGRect(origin: .zero, size: frame.size))
                draw.restoreGState()
            }
        }
        guard let mirrored = draw.makeImage() else { return nil }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let blurred = CIImage(cgImage: mirrored).clampedToExtent()
            .applyingGaussianBlur(sigma: Double(longestSide * blurShare))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15])
            .cropped(to: extent)
        return context.createCGImage(blurred, from: extent)
    }
}
