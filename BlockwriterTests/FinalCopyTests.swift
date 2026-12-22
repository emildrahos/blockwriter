import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Final copy: read mode, copy, paste as blocks")
@MainActor
struct FinalCopyTests {
    @Test func copyFinalCopyPutsMarkdownOnThePasteboard() async throws {
        let (store, _) = try await TestSupport.store(["The **first**.", "  ", "Second."])
        let pasteboard = NSPasteboard.withUniqueName()
        store.copyFinalCopy(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "The **first**.\n\nSecond.")
        pasteboard.releaseGlobally()
    }

    @Test func pasteAsBlocksIsOneUndoStepAndFocusesTheLastNewBlock() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("X\n\nY\nmore", forType: .string)
        TestSupport.step(undo) { store.pasteAsBlocks(from: pasteboard) }
        #expect(store.texts == ["A", "X", "Y\nmore", "B"])
        #expect(store.focusRequest?.target.blockID == store.document.blocks[2].id)
        #expect(undo.undoActionName == "Paste as Blocks")
        undo.undo()
        #expect(store.texts == ["A", "B"])
        pasteboard.releaseGlobally()
    }

    @Test func pastingBlankTextDoesNothing() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        TestSupport.step(undo) { store.pasteAsBlocks("\n \n") }
        #expect(store.texts == ["A"])
        #expect(undo.undoActionName.isEmpty)
    }

    @Test func readModeShowsRenderedFinalCopyWithoutMarkers() {
        let style = TextStyle(typeface: .sans, size: 15)
        let rendered = ReadModeScrollView.render([.init("The **first** _one_."), .init("***Both*** and 5 * 3.")], style: style)
        #expect(rendered.string == "The first one.\n\nBoth and 5 * 3.")
        let bold = rendered.attribute(.font, at: 4, effectiveRange: nil) as? NSFont
        #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        let italic = rendered.attribute(.font, at: 10, effectiveRange: nil) as? NSFont
        #expect(italic?.fontDescriptor.symbolicTraits.contains(.italic) == true)
    }

    @Test func readModeTogglesAndRestoresFocus() async throws {
        let (store, _) = try await TestSupport.store(["A", "B"])
        let id = store.document.blocks[1].id
        store.focusDidChange(to: id, editing: true)
        store.selection = NSRange(location: 1, length: 0)
        store.toggleReadMode()
        #expect(store.isReadMode)
        store.exitReadMode()
        #expect(!store.isReadMode)
        #expect(store.focusRequest?.target == FocusTarget(blockID: id, selection: NSRange(location: 1, length: 0)))
    }

    @Test func escapeLeavesReadMode() async throws {
        let (store, _) = try await TestSupport.store(["A"])
        store.toggleReadMode()
        let view = ReadModeScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        view.onExit = { store.exitReadMode() }
        view.show(store.document.finalCopyItems, style: TextStyle(typeface: .sans, size: 15))
        view.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!store.isReadMode)
    }

    @Test func readModeColumnIsCentred() {
        let view = ReadModeScrollView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
        let style = TextStyle(typeface: .sans, size: 15)
        view.show(["Some text"].map { FinalCopyItem($0) }, style: style)
        view.tile()
        let inset = view.textView.textContainerInset.width
        let column = view.textView.textContainer?.containerSize.width ?? 0
        #expect(abs(inset * 2 + column - view.contentSize.width) <= 1)
        #expect(abs(column - style.columnWidth) <= 1)
    }

    /// Renders read mode when RENDER=1 (see CLAUDE.md).
    @Test func renderReadMode() throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let view = ReadModeScrollView(frame: NSRect(x: 0, y: 0, width: 1100, height: 520))
        view.show([
            "The opening paragraph, settled after a few tries.",
            "The second thought, rewritten: shorter and **clearer** than before. It runs on for a while so that the line wraps inside the column, like *real* prose does.",
            "Příliš žluťoučký kůň úpěl ďábelské ódy.",
        ].map { FinalCopyItem($0) }, style: TextStyle(typeface: .sans, size: 15))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("read-mode.png"))
    }
}
