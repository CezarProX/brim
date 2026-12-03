// AnnotationTextView.swift
// Brim
//
// The inline editor of a text label: a transparent, borderless, multi-line
// NSTextView placed over the label with the exact font, colour and paragraph
// style `TextLayout` draws with, so typing and the committed label coincide.

import AppKit

final class AnnotationTextView: NSTextView {

    /// Called when the user finishes (Return, Esc).
    var onFinish: (() -> Void)?

    static func make(frame: CGRect, wrapWidth: CGFloat, text: String, fontSize: CGFloat, color: NSColor) -> AnnotationTextView {
        let view = AnnotationTextView(frame: frame)
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.backgroundColor = .clear
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: wrapWidth, height: TextLayout.unlimited)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.allowsUndo = true
        view.focusRingType = .none
        view.applyStyle(fontSize: fontSize, color: color)
        view.string = text
        view.applyStyle(fontSize: fontSize, color: color)
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return view
    }

    /// Re-applies the label's font/colour to the typed text and to what is typed next.
    func applyStyle(fontSize: CGFloat, color: NSColor) {
        let attributes = TextLayout.attributes(fontSize: fontSize, color: color)
        typingAttributes = attributes
        defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        textColor = color
        font = TextLayout.font(size: fontSize)
        if let storage = textStorage, storage.length > 0 {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish?()
    }

    /// Shift+Return and Option+Return add a line. Decided from the key event itself: AppKit's
    /// standard key bindings send the same `insertNewline:` for Return and Shift+Return, so
    /// `doCommand(by:)` alone cannot tell them apart.
    override func keyDown(with event: NSEvent) {
        if Self.isLineBreakKey(event) {
            insertText("\n", replacementRange: selectedRange())
            return
        }
        super.keyDown(with: event)
    }

    static func isLineBreakKey(_ event: NSEvent) -> Bool {
        let returnKeyCodes: Set<UInt16> = [36, 76]
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        return returnKeyCodes.contains(event.keyCode) && !flags.isEmpty && flags.isSubset(of: [.shift, .option])
    }

    /// Return finishes; Shift+Return / Option+Return insert a line break.
    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            onFinish?()
        case #selector(NSResponder.insertLineBreak(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            insertText("\n", replacementRange: selectedRange())
        default:
            super.doCommand(by: selector)
        }
    }

    /// A paste keeps the label's style instead of the source's.
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
}
