// AnnotationCanvasView.swift
// Brim
//
// The live, editable annotation canvas. Non-flipped, transparent-background
// NSView that renders `session.document.annotations` via
// `AnnotationRenderer` and turns mouse input into new/updated annotations
// on `session`, dispatching by `session.currentTool`.
//
// Split across files to stay small:
//  - AnnotationCanvasView.swift            drawing + mouse dispatch
//  - AnnotationCanvasView+Drafting.swift    pen / line / arrow / rect / highlighter in-progress state
//  - AnnotationCanvasView+Selection.swift   selection-mode hit-testing, move, hitTest override
//  - AnnotationCanvasView+TextEditing.swift inline NSTextView editor for text labels
//  - AnnotationCanvasView+Crop.swift        crop rubber-band and the dimmed crop overlay

import AppKit

@MainActor
final class AnnotationCanvasView: NSView {

    let session: EditorSession

    // Freehand pen stroke in progress (nil tool-state: see +Drafting.swift).
    var draftPenPoints: [CGPoint] = []

    // Rubber-band draft for line / arrow / rectangle / ellipse / blur / ... .
    var draftStart: CGPoint?
    var draftCurrent: CGPoint?

    // Crop rubber-band in progress (see +Crop.swift).
    var cropDraft: CGRect?

    // Selection-mode drag state.
    var selectionDragOriginal: Annotation?
    var selectionDragStart: CGPoint?
    var selectionDragOffset: CGSize = .zero

    // Resize-handle drag state (see +Handles.swift).
    var handleDragOriginal: Annotation?
    var activeHandle: AnnotationHandle?
    var handleDragPreview: Annotation?
    var handleDragOriginalTextSize: CGSize = .zero

    // Inline text editing state (see +TextEditing.swift).
    var textView: AnnotationTextView?
    var editingAnnotationID: UUID?
    /// The tool that was active when editing began; switching to another one ends the edit.
    var editingTool: AnnotationTool?
    /// Colour the live text is shown (and committed) with.
    var editingColor: NSColor = .systemRed
    /// Last toolbar colour seen, to tell a toolbar change from an unrelated session change.
    var lastToolbarColor: NSColor = .systemRed

    init(session: EditorSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        session.addObserver { [weak self] in self?.handleSessionChanged() }
        session.setTextEditingEndHandler { [weak self] in self?.commitTextEditing() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // In selection mode, clicks that miss every annotation AND every
        // resize handle must not be swallowed by this view, so the overlay
        // behind it (owned by agent-overlay) can still see the click.
        if session.currentTool == nil, let superview {
            let localPoint = convert(point, from: superview)
            if let textView, textView.frame.contains(localPoint) { return super.hitTest(point) }
            if hitTestAnnotation(at: localPoint) == nil, hitTestHandle(at: localPoint) == nil {
                return nil
            }
        }
        return super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // The label being typed is shown by the editor itself, never drawn twice.
        let displayed = session.visibleAnnotations.filter { $0.id != editingAnnotationID }.map { annotation -> Annotation in
            if annotation.id == selectionDragOriginal?.id {
                return translated(annotation, by: selectionDragOffset)
            }
            if annotation.id == handleDragPreview?.id, let preview = handleDragPreview {
                return preview
            }
            return annotation
        }
        let context = session.renderContext(canvasBounds: bounds)
        AnnotationRenderer.drawAll(displayed + draftAnnotations(), context: context)

        drawSelectionOutline()
        drawCropOverlay()
    }

    // MARK: - Mouse dispatch
    //
    // Priority:
    //  1. a resize handle of the selected annotation -> resize drag,
    //  2. selection mode (no tool): any mark under the cursor -> select + move
    //     (double-click on a label edits it); empty space deselects,
    //  3. a drawing tool is active: the text tool edits a label it lands on;
    //     grabbing a mark's stroke/outline selects + moves it; anything else,
    //     including the interior of a rectangle, draws with the tool.

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if session.currentTool == .crop {
            if editingAnnotationID != nil { commitTextEditing() }
            beginCropDraft(at: point)
            return
        }

        if let (annotation, handle) = hitTestHandle(at: point) {
            if editingAnnotationID != nil { commitTextEditing() }
            beginHandleDrag(annotation: annotation, handle: handle, at: point)
            return
        }

        if editingAnnotationID != nil { commitTextEditing() }

        guard let tool = session.currentTool else {
            if event.clickCount >= 2, let label = hitTestTextAnnotation(at: point) {
                session.selectAnnotation(id: label.id)
                beginEditingText(annotation: label)
                return
            }
            beginSelectionDrag(at: point) // deselects on empty space
            return
        }

        if tool == .text, let label = hitTestTextAnnotation(at: point) {
            session.selectAnnotation(id: label.id)
            beginEditingText(annotation: label)
            return
        }

        if hitTestAnnotation(at: point, outlineOnly: true) != nil {
            beginSelectionDrag(at: point, outlineOnly: true)
            return
        }

        switch tool {
        case .pen, .highlighter:
            beginPenStroke(at: point)
        case .text:
            handleTextToolMouseDown(at: point)
        case .counter:
            placeCounter(at: point)
        case .crop:
            beginCropDraft(at: point)
        default:
            beginShapeDraft(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if activeHandle != nil {
            continueHandleDrag(at: point)
            return
        }

        if cropDraft != nil {
            continueCropDraft(at: point)
            return
        }

        if selectionDragOriginal != nil || session.currentTool == nil {
            continueSelectionDrag(at: point)
            return
        }

        guard let tool = session.currentTool else { return }
        switch tool {
        case .pen, .highlighter:
            continuePenStroke(at: point)
        case .text, .counter, .crop:
            break
        default:
            continueShapeDraft(at: point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if activeHandle != nil {
            endHandleDrag(at: point)
            return
        }

        if cropDraft != nil {
            endCropDraft(at: point)
            return
        }

        if selectionDragOriginal != nil || session.currentTool == nil {
            endSelectionDrag(at: point)
            return
        }

        guard let tool = session.currentTool else { return }
        switch tool {
        case .pen, .highlighter:
            commitPenStroke(tool: tool)
        case .text, .counter, .crop:
            break
        default:
            commitShapeDraft(tool: tool)
        }
    }

    override func keyDown(with event: NSEvent) {
        let deleteKeyCodes: Set<UInt16> = [51, 117] // Backspace, Forward Delete
        // Delete the selected annotation in ANY tool mode — unless an inline
        // text field is being edited (then the field owns the key).
        if editingAnnotationID == nil,
           session.selectedAnnotationID != nil,
           deleteKeyCodes.contains(event.keyCode) {
            session.deleteSelected()
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Shared helpers

    /// Returns a copy of `annotation` translated by `offset`, used both for
    /// the live drag preview and to commit the final moved position.
    func translated(_ annotation: Annotation, by offset: CGSize) -> Annotation {
        AnnotationGeometry.translated(annotation, by: offset)
    }

    private func handleSessionChanged() {
        if editingAnnotationID != nil {
            if session.currentTool != editingTool {
                // Switching tools mid-edit keeps what was typed.
                commitTextEditing()
            } else {
                // Colour changes (and other style edits) restyle the live text.
                syncTextEditorStyle()
            }
        }
        needsDisplay = true
    }
}
