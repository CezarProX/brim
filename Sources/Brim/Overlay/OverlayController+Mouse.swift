// OverlayController+Mouse.swift
// Brim
//
// Drag-to-select / move / resize mouse handling. Each `SelectionOverlayView`
// forwards raw view-local points here rather than deciding for itself what
// a click means — a click's meaning (start a new selection vs. move vs.
// resize vs. "the user just switched screens") depends on the cross-screen
// state this controller owns.

import AppKit

extension OverlayController {

    func handleMouseDown(screen: NSScreen, point: CGPoint) {
        windowFor(screen)?.makeKey()

        if activeScreen == screen, let rect = selectionRect {
            let locked = session?.currentTool != nil
            if !locked, let handle = ResizeHandle.hitTest(point, in: rect) {
                dragMode = .resizing(handle: handle, startPoint: point, startRect: rect)
                return
            }
            if rect.contains(point) {
                if !locked {
                    dragMode = .moving(startPoint: point, startRect: rect)
                }
                // Locked (a tool is active): the annotation canvas view
                // sits over this rect and should already own the click.
                // Nothing to do here either way.
                return
            }
            // Clicked outside the current selection -> start a fresh one,
            // discarding this one (and its annotations, once the press
            // turns into a drag).
            if hasAnnotations {
                dragMode = .pendingRestart(screen: screen, startPoint: point)
                return
            }
            discardCurrentSelection()
        } else if let current = activeScreen, current != screen {
            // A selection exists on a *different* screen; starting a drag
            // here moves the single active selection to this screen.
            if hasAnnotations {
                dragMode = .pendingRestart(screen: screen, startPoint: point)
                return
            }
            discardCurrentSelection()
        }

        activeScreen = screen
        dragMode = .creating(startPoint: point)
        refreshAllViewStates()
    }

    func handleMouseDragged(screen: NSScreen, point: CGPoint) {
        if case .pendingRestart(let pressedScreen, let start) = dragMode {
            guard pressedScreen == screen,
                  hypot(point.x - start.x, point.y - start.y) >= Self.restartDragDistance else { return }
            discardCurrentSelection()
            activeScreen = screen
            dragMode = .creating(startPoint: start)
            refreshAllViewStates()
        }
        guard screen == activeScreen else { return }

        switch dragMode {
        case .none, .pendingRestart:
            return

        case .creating(let start):
            let rect = Self.creationRect(from: start, to: point, within: screenBounds(screen))
            views[screen]?.liveDragRect = rect

        case .moving(let start, let startRect):
            let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
            let moved = startRect.offsetBy(dx: delta.width, dy: delta.height)
            selectionRect = clampToScreenBounds(moved, screen: screen)
            views[screen]?.selectionRect = selectionRect
            repositionHostedViews()

        case .resizing(let handle, let start, let startRect):
            let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
            let resized = handle.resized(from: startRect, delta: delta).standardized
            selectionRect = clampToScreenBounds(resized, screen: screen)
            views[screen]?.selectionRect = selectionRect
            repositionHostedViews()
        }
    }

    func handleMouseUp(screen: NSScreen, point: CGPoint) {
        if case .pendingRestart = dragMode {
            // A click, not a drag: the selection and its annotations stay.
            dragMode = .none
            return
        }
        guard screen == activeScreen else { return }
        defer { dragMode = .none }

        switch dragMode {
        case .none, .pendingRestart:
            return

        case .creating(let start):
            let rect = Self.creationRect(from: start, to: point, within: screenBounds(screen))
            views[screen]?.liveDragRect = nil

            if rect.width >= 4, rect.height >= 4 {
                selectionRect = rect
                views[screen]?.selectionRect = rect
                commitSelection(on: screen)
            } else {
                activeScreen = nil
                selectionRect = nil
                refreshAllViewStates()
            }

        case .moving, .resizing:
            break // already committed live during the drag
        }
    }

    /// How far a press outside an annotated selection must travel before it replaces it.
    static let restartDragDistance: CGFloat = 4

    private var hasAnnotations: Bool {
        !(session?.document.annotations.isEmpty ?? true)
    }

    private func screenBounds(_ screen: NSScreen) -> CGRect {
        CGRect(origin: .zero, size: screen.frame.size)
    }

    /// The rect a new drag covers, with the pointer held to the screen it started on. Past the
    /// edge (onto a second display) the events keep coming to this screen's window with
    /// out-of-range points; unclamped, the crop came out narrower than the selection and stretched.
    static func creationRect(from start: CGPoint, to point: CGPoint, within bounds: CGRect) -> CGRect {
        let end = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                          y: min(max(point.y, bounds.minY), bounds.maxY))
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// Keeps a moved/resized selection from being dragged off the screen it
    /// lives on. Selections don't span screens (see the type-level doc
    /// comment on `OverlayController`), so this is a simple same-screen
    /// clamp rather than a multi-monitor reflow.
    func clampToScreenBounds(_ rect: CGRect, screen: NSScreen) -> CGRect {
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        var r = rect.standardized
        r.size.width = min(r.width, bounds.width)
        r.size.height = min(r.height, bounds.height)
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        return r
    }
}
