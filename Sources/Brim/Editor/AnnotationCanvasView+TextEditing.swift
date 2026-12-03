// AnnotationCanvasView+TextEditing.swift
// Brim
//
// Text labels: clicking with the text tool creates a label and edits it in an
// `AnnotationTextView` subview laid out by `TextLayout` (so it sits on the same
// pixels as the committed label). Return or Esc finishes, Shift/Option+Return
// adds a line, a click elsewhere finishes. An empty result is discarded.
// Double-clicking a label (or clicking it with the text tool) edits it again.

import AppKit

extension AnnotationCanvasView: NSTextViewDelegate {

    func handleTextToolMouseDown(at point: CGPoint) {
        if let hit = hitTestTextAnnotation(at: point) {
            beginEditingText(annotation: hit)
            return
        }
        let height = TextLayout.layout(
            text: "", fontSize: session.currentStyle.fontSize, origin: .zero, width: 0, bounds: .zero).box.height
        // The click lands mid-line, like a caret placed in a document.
        let annotation = Annotation(
            tool: .text,
            rect: CGRect(origin: CGPoint(x: point.x, y: point.y + height / 2), size: .zero),
            text: "",
            style: session.currentStyle
        )
        session.addDraftAnnotation(annotation)
        beginEditingText(annotation: annotation)
    }

    func hitTestTextAnnotation(at point: CGPoint) -> Annotation? {
        guard let hit = hitTestAnnotation(at: point), hit.tool == .text else { return nil }
        return hit
    }

    func beginEditingText(annotation: Annotation) {
        // Only one inline editor at a time; commit any prior one first.
        if editingAnnotationID != nil {
            commitTextEditing()
        }

        let layout = TextLayout.layout(for: annotation, bounds: bounds)
        editingAnnotationID = annotation.id
        editingTool = session.currentTool
        editingColor = annotation.style.color
        lastToolbarColor = session.currentStyle.color
        session.setIsEditingText(true)

        let view = AnnotationTextView.make(
            frame: layout.box, wrapWidth: layout.wrapWidth, text: annotation.text,
            fontSize: annotation.style.fontSize, color: annotation.style.color)
        view.delegate = self
        view.onFinish = { [weak self] in self?.commitTextEditing() }

        addSubview(view)
        window?.makeFirstResponder(view)
        textView = view
        needsDisplay = true
    }

    func commitTextEditing() {
        guard let id = editingAnnotationID, let view = textView else { return }
        let typed = view.string
        let color = editingColor

        view.delegate = nil
        view.onFinish = nil
        view.removeFromSuperview()
        textView = nil
        editingAnnotationID = nil
        editingTool = nil
        session.setIsEditingText(false)

        let newText = Self.trimmingTrailingWhitespace(typed)
        // A new label is one undo step once typed, and none if left empty.
        if newText.isEmpty {
            session.discardDraftAnnotation(id: id)
        } else if let existing = session.document.annotations.first(where: { $0.id == id }) {
            var style = existing.style
            style.color = color
            let finished = TextLayout.normalized(existing.with(text: newText).with(style: style), bounds: bounds)
            session.finishDraftAnnotation(finished)
        }

        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        var result = Substring(text)
        while let last = result.last, last.isWhitespace || last.isNewline { result = result.dropLast() }
        return String(result)
    }

    /// Keeps the editor's box in step with what is typed: the top edge stays
    /// put, the box grows right (auto width) and down, and never leaves the canvas.
    func relayoutTextEditor() {
        guard let id = editingAnnotationID, let view = textView,
              let annotation = session.document.annotations.first(where: { $0.id == id }) else { return }
        let layout = TextLayout.layout(
            text: view.string, fontSize: annotation.style.fontSize,
            origin: annotation.rect.origin, width: annotation.rect.width, bounds: bounds)
        view.textContainer?.containerSize = CGSize(width: layout.wrapWidth, height: TextLayout.unlimited)
        view.frame = layout.box
        needsDisplay = true
    }

    /// Toolbar colour changes while typing restyle the live text instead of ending the edit.
    func syncTextEditorStyle() {
        guard let id = editingAnnotationID, let view = textView else { return }
        if session.currentStyle.color != lastToolbarColor {
            lastToolbarColor = session.currentStyle.color
            editingColor = session.currentStyle.color
        }
        let size = session.document.annotations.first(where: { $0.id == id })?.style.fontSize
            ?? session.currentStyle.fontSize
        view.applyStyle(fontSize: size, color: editingColor)
        relayoutTextEditor()
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        relayoutTextEditor()
    }

    func textDidEndEditing(_ notification: Notification) {
        commitTextEditing()
    }
}
