import AppKit
import Testing

@testable import Brim

/// The "Copy" button in the editor window's toolbar: placement, feedback and what lands on the clipboard.
@MainActor
@Suite(.serialized)
struct EditorCopyButtonTests {
    @Test func toolbarListsShareThenCopyThenDone() {
        let toolbar = EditorWindowToolbar()
        let nsToolbar = toolbar.makeToolbar()
        let ids = toolbar.toolbarDefaultItemIdentifiers(nsToolbar).map(\.rawValue)
        #expect(ids.suffix(3) == ["qs.editor.share", "qs.editor.copy", "qs.editor.done"])
        let item = toolbar.toolbar(nsToolbar, itemForItemIdentifier: .init("qs.editor.copy"),
                                   willBeInsertedIntoToolbar: false)
        #expect(item?.view === toolbar.copyButton)
        #expect(toolbar.copyButton.title == L10n.tr("Copy"))
        #expect(item?.toolTip == L10n.tr("Copy to clipboard (⌘C)"))
    }

    @Test func feedbackSwapsAndRevertsWithOnePendingReset() async throws {
        let toolbar = EditorWindowToolbar()
        toolbar.showCopiedFeedback()
        #expect(toolbar.isShowingCopied && toolbar.copyButton.title == L10n.tr("Copied"))
        try await Task.sleep(for: .milliseconds(800))
        toolbar.showCopiedFeedback()  // restarts the timer: the first reset (t=1.2) must not fire
        try await Task.sleep(for: .milliseconds(700))
        #expect(toolbar.isShowingCopied)
        try await Task.sleep(for: .milliseconds(800))
        #expect(!toolbar.isShowingCopied && toolbar.copyButton.title == L10n.tr("Copy"))
    }

    @Test func copyPutsTheRenderedImageOnTheClipboardWithoutClosingOrSaving() throws {
        let settings = AppSettings.shared
        let saved = (settings.playSound, settings.saveHistoryOfClipboardCaptures,
                     settings.preserveTransparency, settings.copyAtOriginalResolution)
        settings.playSound = false
        settings.saveHistoryOfClipboardCaptures = false
        settings.preserveTransparency = true
        settings.copyAtOriginalResolution = true
        let previous = NSPasteboard.general.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        defer {
            (settings.playSound, settings.saveHistoryOfClipboardCaptures,
             settings.preserveTransparency, settings.copyAtOriginalResolution) = saved
            NSPasteboard.general.clearContents()
            for entries in previous {
                let item = NSPasteboardItem()
                for (type, data) in entries { item.setData(data, forType: type) }
                NSPasteboard.general.writeObjects([item])
            }
        }

        var shelfSaves = 0
        let controller = ShelfEditorWindowController(image: Self.solid(300, 200), onSaveToShelf: { _ in shelfSaves += 1 })
        let window = try #require(controller.window)
        defer { window.close() }
        let session = controller.model.session
        let box = Annotation(tool: .rectangle, rect: CGRect(x: 20, y: 20, width: 80, height: 60), style: session.currentStyle)
        session.addDraftAnnotation(box)
        session.finishDraftAnnotation(box)
        let editedBefore = controller.model.isEdited
        #expect(editedBefore)

        controller.perform(.copy)

        let data = try #require(NSPasteboard.general.data(forType: .png))
        let rep = try #require(NSBitmapImageRep(data: data))
        let rendered = controller.model.renderedImage()
        let cg = try #require(rendered.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(rep.pixelsWide == cg.width && rep.pixelsHigh == cg.height)
        #expect(rep.pixelsWide >= 300)
        #expect(controller.model.isEdited == editedBefore)  // not marked saved
        #expect(shelfSaves == 0)
        #expect(window.delegate != nil && controller.window != nil)
        #expect(controller.toolbarController.isShowingCopied)
    }

    @Test func renderedImageCommitsATextLabelStillBeingTyped() throws {
        let controller = ShelfEditorWindowController(image: Self.solid(300, 200), onSaveToShelf: { _ in })
        let window = try #require(controller.window)
        defer { window.close() }
        let canvas = controller.model.canvasHost.canvas
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        // Offscreen, SwiftUI never lays the canvas host into the window; without a window the
        // inline editor cannot become first responder and AppKit ends the edit on the first key.
        if canvas.window == nil { window.contentView?.addSubview(controller.model.canvasHost) }
        let session = controller.model.session
        session.currentTool = .text
        canvas.handleTextToolMouseDown(at: CGPoint(x: 40, y: 100))
        #expect(session.isEditingText)
        let editor = try #require(canvas.textView)
        editor.insertText("hello", replacementRange: editor.selectedRange())
        #expect(!session.document.annotations.contains { $0.text == "hello" })

        _ = controller.model.renderedImage()

        #expect(!session.isEditingText)
        #expect(session.document.annotations.contains { $0.tool == .text && $0.text == "hello" })
    }

    /// Renders the toolbar row in both states to .renders/ for visual review.
    @Test func rendersTheToolbarRowInBothStates() async throws {
        let controller = ShelfEditorWindowController(image: Self.solid(300, 200), onSaveToShelf: { _ in })
        let window = try #require(controller.window)
        window.setContentSize(CGSize(width: 1000, height: 600))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(600))
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".renders")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, copied) in [("editor-toolbar-copy.png", false), ("editor-toolbar-copied.png", true)] {
            if copied { controller.toolbarController.showCopiedFeedback() }
            try await Task.sleep(for: .milliseconds(200))
            let frame = try #require(window.contentView?.superview)
            frame.layoutSubtreeIfNeeded()
            let strip = CGRect(x: 0, y: frame.bounds.height - 60, width: frame.bounds.width, height: 60)
            let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: strip))
            frame.cacheDisplay(in: strip, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name))
        }
    }

    private static func solid(_ w: Int, _ h: Int) -> NSImage {
        let image = NSImage(size: CGSize(width: w, height: h))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        image.unlockFocus()
        return image
    }
}
