import AppKit
import CoreImage
import Foundation
import Vision

/// Clock Depth: the cover's subject cut out so the big clock can sit between the cover and the
/// subject. Vision's foreground mask (macOS 14) does the cutting; a cover with no clear subject
/// gives nil and the scene simply has no depth clock.
enum ClockDepthPolicy {
    /// A subject has to be big enough to matter and small enough that something is left behind it.
    static let coverageRange: ClosedRange<Double> = 0.03...0.82

    static func accepts(coverage: Double) -> Bool {
        coverage.isFinite && coverageRange.contains(coverage)
    }

    /// The clock must stay readable: at least this share of its box is left uncovered by the subject.
    /// A subject that hides the clock completely would just make the clock vanish.
    static let minimumClockVisibility = 0.35

    static func clockStaysVisible(_ share: Double) -> Bool { share.isFinite && share >= minimumClockVisibility }

    /// Longest side of the picture handed to Vision; the cut-out is drawn at the same aspect.
    static let analysisSide: CGFloat = 768
}

/// A subject cut-out the same size as the (down-scaled) cover, transparent everywhere else.
struct ClockDepthCutout: @unchecked Sendable {
    static let gridSide = 64

    let image: CGImage
    /// Share of the picture the subject covers, 0...1.
    let coverage: Double
    /// Subject opacity on a coarse grid (row-major, `gridSide` square, origin top-left), 0...255.
    let alphaGrid: [UInt8]

    init(image: CGImage, coverage: Double, alphaGrid: [UInt8]? = nil) {
        self.image = image
        self.coverage = coverage
        self.alphaGrid = alphaGrid ?? Self.grid(of: image)
    }

    /// Share of `rect` (in a frame of `frame` size the cut-out fills, cropped to cover it) that the
    /// subject leaves uncovered. 1 when the grid is empty, so a missing grid never hides the clock.
    func visibleShare(of rect: CGRect, in frame: CGSize) -> Double {
        let side = Self.gridSide
        guard alphaGrid.count == side * side, frame.width > 0, frame.height > 0, image.width > 0, image.height > 0
        else { return 1 }
        let scale = max(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let origin = CGPoint(x: (frame.width - drawn.width) / 2, y: (frame.height - drawn.height) / 2)
        var seen = 0.0, total = 0.0
        for row in 0..<side {
            for column in 0..<side {
                let point = CGPoint(x: origin.x + (CGFloat(column) + 0.5) / CGFloat(side) * drawn.width,
                                    y: origin.y + (CGFloat(row) + 0.5) / CGFloat(side) * drawn.height)
                guard rect.contains(point) else { continue }
                total += 1
                seen += 1 - Double(alphaGrid[row * side + column]) / 255
            }
        }
        return total == 0 ? 1 : seen / total
    }

    private static func grid(of image: CGImage) -> [UInt8] {
        let side = gridSide
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drew ? pixels : []
    }
}

enum ClockDepthRenderer {
    /// nil when Vision finds no foreground or the subject is unusable (see `ClockDepthPolicy`).
    static func cutout(from source: CGImage) -> ClockDepthCutout? {
        guard let scaled = downscaled(source, side: ClockDepthPolicy.analysisSide) else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: scaled, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
            let instances = observation.allInstances
            let mask = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
            let coverage = coverage(of: mask)
            guard ClockDepthPolicy.accepts(coverage: coverage) else { return nil }
            let masked = try observation.generateMaskedImage(ofInstances: instances, from: handler,
                                                             croppedToInstancesExtent: false)
            let context = CIContext(options: [.useSoftwareRenderer: false])
            guard let image = context.createCGImage(CIImage(cvPixelBuffer: masked), from: CGRect(
                x: 0, y: 0, width: scaled.width, height: scaled.height)) else { return nil }
            return ClockDepthCutout(image: image, coverage: coverage)
        } catch {
            return nil
        }
    }

    /// Share of mask pixels above one half. Reads one-component 8-bit or float masks.
    static func coverage(of mask: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return 0 }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        guard width > 0, height > 0 else { return 0 }
        var lit = 0
        let format = CVPixelBufferGetPixelFormatType(mask)
        for row in 0..<height {
            let line = base.advanced(by: row * stride)
            switch format {
            case kCVPixelFormatType_OneComponent32Float:
                let values = line.assumingMemoryBound(to: Float.self)
                for x in 0..<width where values[x] > 0.5 { lit += 1 }
            case kCVPixelFormatType_OneComponent8:
                let values = line.assumingMemoryBound(to: UInt8.self)
                for x in 0..<width where values[x] > 127 { lit += 1 }
            default:
                return 0
            }
        }
        return Double(lit) / Double(width * height)
    }

    static func downscaled(_ image: CGImage, side: CGFloat) -> CGImage? {
        let longest = CGFloat(max(image.width, image.height))
        let scale = min(1, side / max(longest, 1))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// Runs the cut-out once per song, off the main thread, and remembers the answer (including "none").
@MainActor
final class ClockDepthModel: ObservableObject {
    static let shared = ClockDepthModel()

    @Published private(set) var cutout: ClockDepthCutout?
    private var key: String?
    private var task: Task<Void, Never>?
    private let compute: @Sendable (CGImage) -> ClockDepthCutout?

    init(compute: @escaping @Sendable (CGImage) -> ClockDepthCutout? = { ClockDepthRenderer.cutout(from: $0) }) {
        self.compute = compute
    }

    /// Starts the work for `image` unless the same song is already done or running.
    func prepare(image: NSImage?, key songKey: String) {
        guard key != songKey else { return }
        key = songKey
        task?.cancel()
        cutout = nil
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let compute = compute
        task = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { compute(cg) }.value
            guard !Task.isCancelled, let self, self.key == songKey else { return }
            self.cutout = result
        }
    }

    /// Test and render hook: puts a ready cut-out in place without running Vision.
    func inject(_ cutout: ClockDepthCutout?, key songKey: String) {
        task?.cancel()
        key = songKey
        self.cutout = cutout
    }
}
