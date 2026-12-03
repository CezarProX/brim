import AppKit
import Testing

@testable import Brim

/// The text tool and the canvas' mouse rules, exercised on a real `AnnotationCanvasView`
/// hosted in an offscreen window: what is typed must land on the same pixels as the
/// committed label, stay inside the canvas, and survive the flattened export.
@MainActor
@Suite("Annotation text tool")
struct AnnotationTextToolTests {

    /// `<package root>/.context/text-tool` (gitignored), for looking at the renders by eye.
    private static let outputDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".context/text-tool")
    private static let longText = "The quick brown fox jumps over the lazy dog and keeps running far past the edge"

    // MARK: - Harness

    private struct Host {
        let window: NSWindow
        let canvas: AnnotationCanvasView
        let session: EditorSession
    }

    private func makeHost(size: CGSize = CGSize(width: 320, height: 200),
                          boundsOrigin: CGPoint = .zero,
                          tool: AnnotationTool? = .text,
                          color: NSColor = .systemRed) -> Host {
        let session = EditorSession()
        session.currentTool = tool
        var style = session.currentStyle
        style.color = color
        session.currentStyle = style
        let canvas = AnnotationCanvasView(session: session)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = canvas
        canvas.frame = CGRect(origin: .zero, size: size)
        canvas.setBoundsOrigin(boundsOrigin)
        return Host(window: window, canvas: canvas, session: session)
    }

    private func snapshot(_ canvas: AnnotationCanvasView) throws -> NSBitmapImageRep {
        canvas.layoutSubtreeIfNeeded()
        let rep = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        if let data = rep.bitmapData { memset(data, 0, rep.bytesPerRow * rep.pixelsHigh) }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        return rep
    }

    /// Bounding box of every non-transparent pixel, in points from the bitmap's top-left.
    private func ink(_ rep: NSBitmapImageRep, pointsWide: CGFloat, background: NSColor? = nil) -> CGRect? {
        let scale = CGFloat(rep.pixelsWide) / pointsWide
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let isInk: Bool
                if let background, let bg = background.usingColorSpace(.deviceRGB) {
                    isInk = abs(color.redComponent - bg.redComponent) + abs(color.greenComponent - bg.greenComponent)
                        + abs(color.blueComponent - bg.blueComponent) > 0.3
                } else {
                    isInk = color.alphaComponent > 0.25
                }
                guard isInk else { continue }
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    private func save(_ rep: NSBitmapImageRep, as name: String, over background: NSColor = .white) {
        let size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        let flattened = NSImage(size: size)
        flattened.lockFocus()
        background.setFill()
        NSRect(origin: .zero, size: size).fill()
        rep.draw(in: NSRect(origin: .zero, size: size))
        flattened.unlockFocus()
        guard let tiff = flattened.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?
            .representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)
        try? png.write(to: Self.outputDirectory.appendingPathComponent("\(name).png"))
    }

    private func bitmap(of image: NSImage) throws -> NSBitmapImageRep {
        let tiff = try #require(image.tiffRepresentation)
        return try #require(NSBitmapImageRep(data: tiff))
    }

    private func whiteImage(_ size: CGSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
    }

    private func type(_ text: String, into host: Host) throws {
        let view = try #require(host.canvas.textView)
        view.insertText(text, replacementRange: view.selectedRange())
    }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in host: Host, clickCount: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: host.window.windowNumber, context: nil, eventNumber: 0,
            clickCount: clickCount, pressure: 1))
    }

    private func click(_ host: Host, at point: CGPoint, clickCount: Int = 1) throws {
        host.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, in: host, clickCount: clickCount))
        host.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, in: host, clickCount: clickCount))
    }

    private func drag(_ host: Host, from start: CGPoint, to end: CGPoint) throws {
        host.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: host))
        host.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2), in: host))
        host.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: host))
        host.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, in: host))
    }

    // MARK: - Typing = committed

    @Test func longTextWrapsInsideTheCanvasAndKeepsItsPixelsOnCommit() throws {
        let host = makeHost()
        let canvas = host.canvas
        canvas.handleTextToolMouseDown(at: CGPoint(x: 24, y: 150))
        try type("Hi", into: host)
        let view = try #require(canvas.textView)
        let topAfterShortText = view.frame.maxY
        let emptyEditor = try snapshot(canvas)
        save(emptyEditor, as: "1-editing-short")

        try type(" " + Self.longText, into: host)
        #expect(view.frame.maxY == topAfterShortText, "the top edge stays put while lines are added")
        #expect(canvas.bounds.contains(view.frame), "the box never leaves the canvas: \(view.frame)")
        #expect(view.frame.maxX <= canvas.bounds.maxX + 0.5)
        #expect(view.frame.height > TextLayout.layout(text: "x", fontSize: 18, origin: .zero, width: 0, bounds: .zero).box.height * 1.8,
                "long text wraps onto more lines instead of scrolling out of view")

        let editing = try snapshot(canvas)
        save(editing, as: "2-editing-long-wrapped")
        let editingInk = try #require(ink(editing, pointsWide: canvas.bounds.width))

        canvas.commitTextEditing()
        #expect(host.session.document.annotations.map(\.text) == ["Hi " + Self.longText])
        let committed = try snapshot(canvas)
        save(committed, as: "3-committed-long-wrapped")
        let committedInk = try #require(ink(committed, pointsWide: canvas.bounds.width))

        for (name, a, b) in [("minX", editingInk.minX, committedInk.minX), ("minY", editingInk.minY, committedInk.minY),
                             ("maxX", editingInk.maxX, committedInk.maxX), ("maxY", editingInk.maxY, committedInk.maxY)] {
            #expect(abs(a - b) <= 1.5, "\(name): editing \(a) vs committed \(b)")
        }
        #expect(CGRect(origin: .zero, size: canvas.bounds.size).contains(committedInk))
    }

    @Test func shortLabelDoesNotJumpOnCommit() throws {
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 40, y: 100))
        try type("Label", into: host)
        let editing = try snapshot(host.canvas)
        let editingInk = try #require(ink(editing, pointsWide: 320))
        host.canvas.commitTextEditing()
        let committedSnap = try snapshot(host.canvas)
        let committedInk = try #require(ink(committedSnap, pointsWide: 320))
        #expect(abs(editingInk.minX - committedInk.minX) <= 1.5 && abs(editingInk.minY - committedInk.minY) <= 1.5)
        #expect(abs(editingInk.width - committedInk.width) <= 1.5 && abs(editingInk.height - committedInk.height) <= 1.5)
        #expect(!host.canvas.subviews.contains { $0 is NSTextView })
    }

    @Test func editedLabelIsNotDrawnTwiceWhileTyping() throws {
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 40, y: 100))
        try type("Once", into: host)
        host.canvas.commitTextEditing()
        let committedSnap = try snapshot(host.canvas)
        let committed = try #require(ink(committedSnap, pointsWide: 320))
        host.canvas.beginEditingText(annotation: host.session.document.annotations[0])
        let editingSnap = try snapshot(host.canvas)
        let editing = try #require(ink(editingSnap, pointsWide: 320))
        // A label drawn under the editor at a different spot would widen the ink box.
        #expect(abs(editing.width - committed.width) <= 1.5 && abs(editing.height - committed.height) <= 1.5)
        #expect(abs(editing.minY - committed.minY) <= 1.5)
    }

    // MARK: - Edges

    private static let edgeCases: [(String, CGPoint)] = [
        ("right", CGPoint(x: 305, y: 100)), ("bottom", CGPoint(x: 100, y: 3)), ("top", CGPoint(x: 100, y: 199)),
        ("left", CGPoint(x: 1, y: 100)), ("corner", CGPoint(x: 316, y: 4)),
    ]

    @Test(arguments: edgeCases.map(\.0)) func labelsNearAnyEdgeStayInsideAndExport(name: String) throws {
        let point = try #require(Self.edgeCases.first { $0.0 == name }?.1)
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: point)
        try type("Edge label that is rather long", into: host)
        let view = try #require(host.canvas.textView)
        #expect(host.canvas.bounds.contains(view.frame), "\(name): editor \(view.frame)")
        host.canvas.commitTextEditing()

        let snap = try snapshot(host.canvas)
        save(snap, as: "edge-\(name)-canvas")
        let canvasInk = try #require(ink(snap, pointsWide: 320), "\(name): label visible on canvas")
        #expect(CGRect(x: 0, y: 0, width: 320, height: 200).insetBy(dx: -0.5, dy: -0.5).contains(canvasInk), "\(name): \(canvasInk)")

        let size = CGSize(width: 320, height: 200)
        let flat = host.session.render(over: whiteImage(size), canvasSize: size)
        let rep = try bitmap(of: flat)
        save(rep, as: "edge-\(name)-export")
        let exported = try #require(ink(rep, pointsWide: 320, background: .white), "\(name): label present in export")
        #expect(abs(exported.minX - canvasInk.minX) <= 1.5 && abs(exported.maxX - canvasInk.maxX) <= 1.5, "\(name): x")
        #expect(abs(exported.minY - canvasInk.minY) <= 1.5 && abs(exported.maxY - canvasInk.maxY) <= 1.5, "\(name): y")
    }

    @Test func nonZeroBoundsOriginKeepsLabelsInsideAndInTheCroppedExport() throws {
        let image = CGSize(width: 400, height: 300)
        let visible = CGRect(x: 60, y: 40, width: 220, height: 140)
        let host = makeHost(size: visible.size, boundsOrigin: visible.origin)
        #expect(host.canvas.bounds == visible)
        // Near the visible right and bottom edge, which is NOT the image edge.
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: visible.maxX - 12, y: visible.minY + 6))
        try type("Cropped canvas label with a longer sentence", into: host)
        let view = try #require(host.canvas.textView)
        #expect(visible.contains(view.frame), "editor \(view.frame) inside \(visible)")
        host.canvas.commitTextEditing()

        let snap = try snapshot(host.canvas)
        save(snap, as: "nonzero-origin-canvas")
        let canvasInk = try #require(ink(snap, pointsWide: visible.width))

        host.session.setCrop(visible)
        let output = StyledScreenshotExporter.render(
            image: whiteImage(image), annotations: host.session.document.annotations, style: .plain)
        let rep = try bitmap(of: output)
        save(rep, as: "nonzero-origin-export")
        #expect(abs(output.size.width - visible.width) < 1 && abs(output.size.height - visible.height) < 1)
        let exported = try #require(ink(rep, pointsWide: visible.width, background: .white))
        #expect(CGRect(origin: .zero, size: visible.size).insetBy(dx: -0.5, dy: -0.5).contains(exported))
        #expect(abs(exported.minX - canvasInk.minX) <= 1.5 && abs(exported.maxX - canvasInk.maxX) <= 1.5)
        #expect(abs(exported.minY - canvasInk.minY) <= 1.5 && abs(exported.maxY - canvasInk.maxY) <= 1.5)
    }

    // MARK: - Keys

    @Test func returnFinishesAndShiftOrOptionReturnAddsALine() throws {
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 120))
        try type("one", into: host)
        let view = try #require(host.canvas.textView)
        let oneLine = view.frame.height
        view.doCommand(by: #selector(NSResponder.insertLineBreak(_:)))
        try type("two", into: host)
        view.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        try type("three", into: host)
        #expect(view.string == "one\ntwo\nthree" && host.canvas.editingAnnotationID != nil)
        #expect(abs(view.frame.height - oneLine * 3) <= 3, "three lines tall")
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(host.canvas.editingAnnotationID == nil && !host.session.isEditingText)
        #expect(host.session.document.annotations.map(\.text) == ["one\ntwo\nthree"])
        #expect(host.session.document.canUndo)
        host.session.undo()
        #expect(host.session.document.annotations.isEmpty && !host.session.canUndo)
    }

    /// Real key events, through AppKit's key bindings: the same `insertNewline:` arrives for Return
    /// and Shift+Return, so the line break has to be decided from the event.
    @Test func realShiftReturnKeyAddsALineAndPlainReturnFinishes() throws {
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 120))
        try type("one", into: host)
        let view = try #require(host.canvas.textView)
        func returnKey(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: "\r",
                             charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        }
        view.keyDown(with: returnKey(.shift))
        try type("two", into: host)
        view.keyDown(with: returnKey(.option))
        try type("three", into: host)
        #expect(view.string == "one\ntwo\nthree" && host.session.isEditingText)
        view.keyDown(with: returnKey([]))
        #expect(!host.session.isEditingText)
        #expect(host.session.document.annotations.map(\.text) == ["one\ntwo\nthree"])
    }

    @Test func escapeFinishesAndEmptyTextLeavesNothing() throws {
        let host = makeHost()
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 120))
        try type("kept", into: host)
        try #require(host.canvas.textView).cancelOperation(nil)
        #expect(host.session.document.annotations.map(\.text) == ["kept"])

        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 60))
        try type("  \n ", into: host)
        host.session.endTextEditing()
        #expect(host.session.document.annotations.map(\.text) == ["kept"], "whitespace-only is discarded")
        host.session.undo()
        #expect(host.session.document.annotations.isEmpty && !host.session.canUndo, "one undo step per label")
    }

    @Test func keyCommandsLeaveReturnToTheTextViewWhileEditing() {
        func map(_ code: UInt16, _ mods: NSEvent.ModifierFlags = []) -> EditorKeyCommand? {
            EditorKeyCommand.command(keyCode: code, characters: "\r", modifiers: mods, isEditingText: true)
        }
        #expect(map(36) == nil && map(36, .shift) == nil && map(36, .option) == nil)
        #expect(map(53) == .escape)
    }

    // MARK: - Selection and mouse rules

    private func addLabel(_ host: Host, at origin: CGPoint, text: String = "Label") -> Annotation {
        let label = Annotation(tool: .text, rect: CGRect(origin: origin, size: .zero), text: text,
                               style: AnnotationStyle(color: .systemRed, lineWidth: 3, fontSize: 18))
        host.session.addAnnotation(label)
        return label
    }

    @Test func singleClickSelectsALabelAndDoubleClickEditsIt() throws {
        let host = makeHost(tool: nil)
        let label = addLabel(host, at: CGPoint(x: 40, y: 120))
        let inside = CGPoint(x: 50, y: 110)
        try click(host, at: inside)
        #expect(host.session.selectedAnnotationID == label.id)
        #expect(host.canvas.editingAnnotationID == nil, "a plain click selects, it does not edit")

        try click(host, at: inside, clickCount: 2)
        #expect(host.canvas.editingAnnotationID == label.id && host.session.isEditingText)
        #expect(host.canvas.textView?.string == "Label")
        host.canvas.commitTextEditing()

        // Dragging moves it.
        try drag(host, from: inside, to: CGPoint(x: 90, y: 80))
        let moved = try #require(host.session.document.annotations.first)
        #expect(abs(moved.rect.origin.x - 80) <= 0.5 && abs(moved.rect.origin.y - 90) <= 0.5, "\(moved.rect)")
    }

    @Test func clickingALabelWithTheTextToolEditsIt() throws {
        let host = makeHost(tool: .text)
        let label = addLabel(host, at: CGPoint(x: 40, y: 120))
        try click(host, at: CGPoint(x: 50, y: 110))
        #expect(host.canvas.editingAnnotationID == label.id)
        #expect(host.session.document.annotations.count == 1, "no second label is created")
    }

    @Test func emptyCanvasClickInSelectionModeFallsThrough() throws {
        let host = makeHost(tool: nil)
        _ = addLabel(host, at: CGPoint(x: 40, y: 120))
        let container = NSView(frame: host.canvas.frame)
        container.addSubview(host.canvas)
        #expect(host.canvas.hitTest(CGPoint(x: 300, y: 10)) == nil, "empty space is not swallowed")
        #expect(host.canvas.hitTest(CGPoint(x: 50, y: 110)) === host.canvas)
    }

    @Test func drawingInsideAnUnfilledRectangleStartsANewArrow() throws {
        let host = makeHost(tool: .arrow)
        let rect = Annotation(tool: .rectangle, rect: CGRect(x: 40, y: 40, width: 200, height: 120),
                              style: AnnotationStyle(color: .systemBlue, lineWidth: 3))
        host.session.addAnnotation(rect)
        try drag(host, from: CGPoint(x: 80, y: 80), to: CGPoint(x: 200, y: 130))
        let marks = host.session.document.annotations
        #expect(marks.map(\.tool) == [.rectangle, .arrow], "an arrow is added, the rectangle is left alone")
        #expect(marks[0].rect == rect.rect)

        // Grabbing the outline still moves the rectangle.
        try drag(host, from: CGPoint(x: 40, y: 100), to: CGPoint(x: 60, y: 100))
        #expect(host.session.document.annotations[0].rect.origin.x == 60)
    }

    @Test func rectangleHitTestsOnItsOutlineInSelectionMode() throws {
        let host = makeHost(tool: nil)
        host.session.addAnnotation(Annotation(tool: .rectangle, rect: CGRect(x: 40, y: 40, width: 200, height: 120)))
        #expect(host.canvas.hitTestAnnotation(at: CGPoint(x: 140, y: 100)) == nil, "inside an unfilled rectangle")
        #expect(host.canvas.hitTestAnnotation(at: CGPoint(x: 40, y: 100)) != nil, "on its edge")
    }

    // MARK: - Style while typing

    @Test func changingColourWhileTypingRestylesTheLiveText() throws {
        let host = makeHost(tool: .text, color: .systemRed)
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 120))
        try type("colour", into: host)
        var style = host.session.currentStyle
        style.color = .systemBlue
        host.session.currentStyle = style
        #expect(host.canvas.editingAnnotationID != nil && host.session.isEditingText, "still editing")
        #expect(host.canvas.textView?.textColor == .systemBlue)
        try type("!", into: host)
        host.canvas.commitTextEditing()
        let label = try #require(host.session.document.annotations.first)
        #expect(label.text == "colour!" && label.style.color == .systemBlue)
    }

    @Test func switchingToAnotherToolStillCommitsTheText() throws {
        let host = makeHost(tool: .text)
        host.canvas.handleTextToolMouseDown(at: CGPoint(x: 30, y: 120))
        try type("kept", into: host)
        host.session.currentTool = .arrow
        #expect(host.canvas.editingAnnotationID == nil)
        #expect(host.session.document.annotations.map(\.text) == ["kept"])
    }

    // MARK: - Handles

    @Test func widthHandlesSetTheWrapWidthAndStayInsideTheCanvas() throws {
        let host = makeHost(tool: nil)
        var label = addLabel(host, at: CGPoint(x: 30, y: 150), text: "alpha beta gamma delta epsilon zeta eta theta")
        host.session.selectAnnotation(id: label.id)
        let canvas = host.canvas
        let autoBox = TextLayout.layout(for: label, bounds: canvas.bounds).box

        let handles = canvas.handlePositions(for: label)
        #expect(handles.count == 3)
        for (_, position) in handles { #expect(canvas.bounds.insetBy(dx: 5, dy: 5).contains(position), "\(position)") }

        let rightHandle = try #require(handles.first { if case .textWidth(false) = $0.0 { return true } else { return false } }).1
        label = try #require(host.session.document.annotations.first)
        let target = CGPoint(x: autoBox.minX + 120, y: rightHandle.y)
        try drag(host, from: rightHandle, to: target)
        let resized = try #require(host.session.document.annotations.first)
        #expect(abs(resized.rect.width - 120) <= 1, "width set by the handle: \(resized.rect.width)")
        let wrapped = TextLayout.layout(for: resized, bounds: canvas.bounds).box
        #expect(wrapped.height > autoBox.height * 1.5 && abs(wrapped.maxY - autoBox.maxY) < 0.5, "wraps, top edge fixed")

        // A label right at the canvas edge still has all its handles inside and grabbable.
        let edge = addLabel(host, at: CGPoint(x: 400, y: 20), text: "edge")
        for (handle, position) in canvas.handlePositions(for: edge) {
            #expect(canvas.bounds.contains(position), "\(handle) at \(position)")
        }
    }

    @Test func cornerHandleScalesTheFontAroundTheTopLeft() throws {
        let host = makeHost(tool: nil)
        let label = addLabel(host, at: CGPoint(x: 30, y: 150), text: "Scale me")
        host.session.selectAnnotation(id: label.id)
        let box = TextLayout.layout(for: label, bounds: host.canvas.bounds).box
        let corner = try #require(host.canvas.handlePositions(for: label).first {
            if case .textScale = $0.0 { return true } else { return false } }).1
        try drag(host, from: corner, to: CGPoint(x: box.minX + box.width * 2, y: corner.y))
        let scaled = try #require(host.session.document.annotations.first)
        #expect(abs(scaled.style.fontSize - 36) <= 1, "\(scaled.style.fontSize)")
        let after = TextLayout.layout(for: scaled, bounds: host.canvas.bounds).box
        #expect(abs(after.minX - box.minX) < 0.5 && abs(after.maxY - box.maxY) < 0.5)
    }
}
