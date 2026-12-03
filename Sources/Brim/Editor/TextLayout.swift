// TextLayout.swift
// Brim
//
// The ONE place that decides where a text label's pixels go. The inline
// editor, the live and exported drawing, hit-testing, selection handles and
// the flattened export all call it, so a label lands on the same pixels while
// it is typed and after it is committed.
//
// Model (canvas is non-flipped, origin bottom-left):
//  - `rect.origin` is the TOP-LEFT anchor of the label; the box hangs down
//    from `origin.y`, so adding lines never moves the top edge.
//  - `rect.size.width` is the wrap width; 0 means "auto": the label grows to
//    the right and wraps at the canvas' right edge.
//  - The box is always shifted to stay inside `bounds` (an empty `bounds`
//    means "unbounded", used by callers that have no canvas).

import AppKit

enum TextLayout {

    /// Narrowest a label may be (also the clickable width of an empty one).
    static let minimumWidth: CGFloat = 10
    /// Auto-width labels never wrap narrower than this many font sizes, so a
    /// click near the right edge shifts the label in instead of stacking letters.
    static let minimumAutoWidthInEms: CGFloat = 8
    static let unlimited: CGFloat = 100_000

    struct Result {
        /// Where the label is drawn / edited, in canvas coordinates.
        var box: CGRect
        /// Width the text wraps at.
        var wrapWidth: CGFloat
        /// Top-left anchor to store so the label stays where it is shown.
        var anchor: CGPoint { CGPoint(x: box.minX, y: box.maxY) }
    }

    static func font(size: CGFloat) -> NSFont {
        .systemFont(ofSize: size, weight: .medium)
    }

    static func attributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = .left
        return [.font: font(size: fontSize), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private static let drawOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    // MARK: - Layout

    static func layout(for annotation: Annotation, bounds: CGRect) -> Result {
        layout(text: annotation.text, fontSize: annotation.style.fontSize,
               origin: annotation.rect.origin, width: annotation.rect.width, bounds: bounds)
    }

    static func layout(text: String, fontSize: CGFloat, origin: CGPoint, width: CGFloat, bounds: CGRect) -> Result {
        let limited = !bounds.isEmpty
        var wrapWidth: CGFloat
        if width > 0 {
            wrapWidth = max(minimumWidth, width)
        } else if limited {
            let left = max(origin.x, bounds.minX)
            wrapWidth = max(bounds.maxX - left, minimumAutoWidthInEms * fontSize)
        } else {
            wrapWidth = unlimited
        }
        if limited { wrapWidth = min(wrapWidth, bounds.width) }

        let measured = measure(text, fontSize: fontSize, wrapWidth: wrapWidth)
        let boxWidth = width > 0 ? wrapWidth : min(wrapWidth, max(minimumWidth, measured.width))
        let size = CGSize(width: boxWidth, height: measured.height)
        guard limited else {
            return Result(box: CGRect(x: origin.x, y: origin.y - size.height, width: size.width, height: size.height),
                          wrapWidth: wrapWidth)
        }

        let x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        let top = size.height >= bounds.height
            ? bounds.maxY
            : min(max(origin.y, bounds.minY + size.height), bounds.maxY)
        return Result(box: CGRect(x: x, y: top - size.height, width: size.width, height: size.height),
                      wrapWidth: wrapWidth)
    }

    /// Size of `text` wrapped at `wrapWidth`; always at least one line tall, and a
    /// trailing newline counts as a (still empty) extra line, like the editor shows.
    private static func measure(_ text: String, fontSize: CGFloat, wrapWidth: CGFloat) -> CGSize {
        let probe = text.isEmpty ? " " : (text.hasSuffix("\n") ? text + "\u{200B}" : text)
        let attributed = NSAttributedString(string: probe, attributes: attributes(fontSize: fontSize, color: .black))
        let rect = attributed.boundingRect(
            with: CGSize(width: wrapWidth, height: unlimited), options: drawOptions)
        return CGSize(width: ceil(min(rect.width, wrapWidth)), height: ceil(rect.height))
    }

    // MARK: - Drawing

    /// Draws `annotation` into the current (non-flipped) graphics context.
    static func draw(_ annotation: Annotation, bounds: CGRect) {
        guard !annotation.text.isEmpty else { return }
        let box = layout(for: annotation, bounds: bounds).box
        let attributed = NSAttributedString(
            string: annotation.text,
            attributes: attributes(fontSize: annotation.style.fontSize, color: annotation.style.color))
        attributed.draw(with: box, options: drawOptions, context: nil)
    }

    /// `annotation` with its anchor replaced by where the label is actually shown,
    /// so a stored position never sits outside the canvas.
    static func normalized(_ annotation: Annotation, bounds: CGRect) -> Annotation {
        guard annotation.tool == .text else { return annotation }
        let anchor = layout(for: annotation, bounds: bounds).anchor
        return annotation.with(rect: CGRect(origin: anchor, size: CGSize(width: annotation.rect.width, height: 0)))
    }
}
