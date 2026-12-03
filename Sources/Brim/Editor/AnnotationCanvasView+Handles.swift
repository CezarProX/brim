// AnnotationCanvasView+Handles.swift
// Brim
//
// Resize handles for the selected annotation, available in ANY tool mode:
//  - line / arrow / straight highlighter: a handle on each endpoint (drag to resize
//    or re-aim the shape),
//  - rectangle: a handle on each corner (opposite corner stays anchored),
//  - text: a handle on the middle of the left and right edges (drag to set
//    the wrap width) and a corner handle that scales the font. Handles are
//    kept inside the canvas so they can always be grabbed,
//  - curved arrow: both endpoints plus the bend (control) point,
//  - ellipse / blur / pixelate / spotlight / magnifier: rect corners,
//  - pen, freehand highlighter, step counter: no handles (move-only).
//
// Dragging previews the resize live and commits it as a single undo step on
// mouseUp, mirroring how drafting and move-drags already work.

import AppKit

/// Which handle of the selected annotation a drag grabbed.
enum AnnotationHandle {
    case endpoint(Int)
    case rectCorner(anchor: CGPoint)
    case textScale
    /// The left (`leading`) or right edge of a text label: sets its wrap width.
    case textWidth(leading: Bool)
}

extension AnnotationCanvasView {

    private var handleHitRadius: CGFloat { 10 }
    private var handleDrawRadius: CGFloat { 5 }

    /// `point` moved inside the canvas far enough that a handle drawn there stays fully visible.
    private func insideCanvas(_ point: CGPoint) -> CGPoint {
        let inset = handleDrawRadius + 1
        let area = bounds.insetBy(dx: min(inset, bounds.width / 2), dy: min(inset, bounds.height / 2))
        guard !area.isEmpty else { return point }
        return CGPoint(x: min(max(point.x, area.minX), area.maxX), y: min(max(point.y, area.minY), area.maxY))
    }

    // MARK: - Handle geometry

    /// Handle positions for `annotation`, in canvas coordinates.
    func handlePositions(for annotation: Annotation) -> [(AnnotationHandle, CGPoint)] {
        switch annotation.tool {
        case .line, .arrow, .curvedArrow, .highlighter:
            let points = annotation.points
            // Freehand highlighter strokes are move-only, like the pen.
            guard points.count >= 2, annotation.tool != .highlighter || points.count == 2 else { return [] }
            return points.indices.map { (.endpoint($0), points[$0]) }
        case .rectangle, .ellipse, .blur, .pixelate, .spotlight, .magnifier:
            let r = annotation.rect.standardized
            return [
                (.rectCorner(anchor: CGPoint(x: r.maxX, y: r.maxY)), CGPoint(x: r.minX, y: r.minY)),
                (.rectCorner(anchor: CGPoint(x: r.minX, y: r.maxY)), CGPoint(x: r.maxX, y: r.minY)),
                (.rectCorner(anchor: CGPoint(x: r.maxX, y: r.minY)), CGPoint(x: r.minX, y: r.maxY)),
                (.rectCorner(anchor: CGPoint(x: r.minX, y: r.minY)), CGPoint(x: r.maxX, y: r.maxY))
            ]
        case .text:
            guard !annotation.text.isEmpty else { return [] }
            let box = TextLayout.layout(for: annotation, bounds: bounds).box
            return [
                (.textScale, insideCanvas(CGPoint(x: box.maxX, y: box.minY))),
                (.textWidth(leading: false), insideCanvas(CGPoint(x: box.maxX, y: box.midY))),
                (.textWidth(leading: true), insideCanvas(CGPoint(x: box.minX, y: box.midY)))
            ]
        case .pen, .counter, .crop:
            return []
        }
    }

    /// Hit-tests the handles of the currently selected annotation.
    func hitTestHandle(at point: CGPoint) -> (Annotation, AnnotationHandle)? {
        guard let id = session.selectedAnnotationID,
              let annotation = session.document.annotations.first(where: { $0.id == id }) else {
            return nil
        }
        guard id != editingAnnotationID else { return nil }
        // The nearest handle wins when two are in reach (a one-line label's are close together).
        let candidates = handlePositions(for: annotation)
            .map { (handle: $0.0, distance: hypot(point.x - $0.1.x, point.y - $0.1.y)) }
            .filter { $0.distance <= handleHitRadius }
        guard let best = candidates.min(by: { $0.distance < $1.distance }) else { return nil }
        return (annotation, best.handle)
    }

    // MARK: - Handle drag lifecycle

    func beginHandleDrag(annotation: Annotation, handle: AnnotationHandle, at point: CGPoint) {
        handleDragOriginal = annotation
        activeHandle = handle
        handleDragPreview = nil
        if case .textScale = handle {
            handleDragOriginalTextSize = AnnotationRenderer.textSize(for: annotation, canvasBounds: bounds)
        }
        needsDisplay = true
    }

    func continueHandleDrag(at point: CGPoint) {
        guard let original = handleDragOriginal, let handle = activeHandle else { return }
        handleDragPreview = resized(original, handle: handle, to: point)
        needsDisplay = true
    }

    func endHandleDrag(at point: CGPoint) {
        defer {
            handleDragOriginal = nil
            activeHandle = nil
            handleDragPreview = nil
            handleDragOriginalTextSize = .zero
            needsDisplay = true
        }
        guard let original = handleDragOriginal, let handle = activeHandle else { return }
        let final = resized(original, handle: handle, to: point)
        session.updateAnnotation(final)
    }

    // MARK: - Resize math

    private func resized(_ annotation: Annotation, handle: AnnotationHandle, to point: CGPoint) -> Annotation {
        switch handle {
        case .endpoint(let index):
            guard annotation.points.indices.contains(index) else { return annotation }
            var points = annotation.points
            points[index] = point
            return annotation.with(points: points)

        case .rectCorner(let anchor) where annotation.tool == .magnifier:
            return annotation.with(rect: Self.squareRect(from: anchor, to: point))

        case .rectCorner(let anchor):
            let rect = CGRect(
                x: min(anchor.x, point.x),
                y: min(anchor.y, point.y),
                width: abs(point.x - anchor.x),
                height: abs(point.y - anchor.y)
            )
            return annotation.with(rect: rect)

        case .textScale:
            let originalSize = handleDragOriginalTextSize
            guard originalSize.width > 1 else { return annotation }
            let box = TextLayout.layout(for: annotation, bounds: bounds).box
            let scale = max(0.2, (point.x - box.minX) / originalSize.width)
            var copy = annotation
            let newFontSize = min(288, max(8, annotation.style.fontSize * scale))
            // A set width scales with the type so the line breaks stay where they were.
            let width = annotation.rect.width > 0 ? annotation.rect.width * newFontSize / annotation.style.fontSize : 0
            copy.style.fontSize = newFontSize
            copy.rect = CGRect(x: box.minX, y: box.maxY, width: width, height: 0)
            return copy

        case .textWidth(let leading):
            let box = TextLayout.layout(for: annotation, bounds: bounds).box
            let limit = bounds.isEmpty ? CGRect(x: -TextLayout.unlimited, y: 0, width: 2 * TextLayout.unlimited, height: 0) : bounds
            let minimum = TextLayout.minimumWidth * 2
            let x = leading
                ? min(max(point.x, limit.minX), box.maxX - minimum)
                : max(min(point.x, limit.maxX), box.minX + minimum)
            let left = leading ? x : box.minX
            let right = leading ? box.maxX : x
            return annotation.with(rect: CGRect(x: left, y: box.maxY, width: right - left, height: 0))
        }
    }

    // MARK: - Drawing

    /// Draws the selection handles for `annotation` (already the displayed /
    /// preview variant). Called from `drawSelectionOutline()`.
    func drawHandles(for annotation: Annotation) {
        for (_, position) in handlePositions(for: annotation) {
            let rect = CGRect(
                x: position.x - handleDrawRadius,
                y: position.y - handleDrawRadius,
                width: handleDrawRadius * 2,
                height: handleDrawRadius * 2
            )
            let path = NSBezierPath(ovalIn: rect)
            NSColor.white.setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }
}
