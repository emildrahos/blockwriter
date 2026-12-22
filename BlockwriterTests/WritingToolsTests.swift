import AppKit
import SwiftUI
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store & canvas: bold/italic, focus mode, typewriter, find")
@MainActor
struct WritingToolsTests {
    @Test func boldWrapsSelectionAsOneUndoStep() async throws {
        let (store, undo) = try await TestSupport.store(["a word here"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        store.selection = NSRange(location: 2, length: 4)
        #expect(store.canToggleEmphasis)
        TestSupport.step(undo) { store.toggleEmphasis(.bold) }
        #expect(store.texts == ["a **word** here"])
        #expect(store.focusRequest?.target.selection == NSRange(location: 4, length: 4))
        #expect(undo.undoActionName == "Bold")
        TestSupport.step(undo) { store.toggleEmphasis(.bold) }      // toggles back
        #expect(store.texts == ["a word here"])
        undo.undo()
        #expect(store.texts == ["a **word** here"])
    }

    @Test func emphasisNeedsEditing() async throws {
        let (store, _) = try await TestSupport.store(["text"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        #expect(!store.canToggleEmphasis)
    }

    @Test func focusModeDimsOtherBlocksAndIsSaved() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        TestSupport.step(undo) { store.toggleFocusMode() }
        #expect(store.isFocusMode && store.document.settings.focusMode)
        TestSupport.sync(scroll, store)
        let alphas = scroll.canvas.blockViews.map(\.alphaValue)
        #expect(alphas == [FocusDimming.medium.alpha, 1, FocusDimming.medium.alpha])
        // The current find match's block is not dimmed.
        store.showFind()
        store.findQuery = "C"
        store.findNext()
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews[2].alphaValue == 1)
        store.closeFind()
        undo.undo()
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews.allSatisfy { $0.alphaValue == 1 })
    }

    @Test func panelsComeBackAfterFocusMode() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        store.showsSidebar = true
        store.showsInspector = true
        let sidebar = DocumentWindow.sidebarVisibility(store)
        let inspector = DocumentWindow.inspectorPresented(store)
        TestSupport.step(undo) { store.toggleFocusMode() }
        #expect(sidebar.wrappedValue == .detailOnly && !inspector.wrappedValue)
        sidebar.wrappedValue = .detailOnly          // the split view writes back the hidden state
        inspector.wrappedValue = false
        TestSupport.step(undo) { store.toggleFocusMode() }
        #expect(sidebar.wrappedValue == .all && inspector.wrappedValue)
        sidebar.wrappedValue = .detailOnly          // outside focus mode the user's choice is kept
        #expect(!store.showsSidebar)
    }

    @Test func typewriterLeavesRoomToCentreFirstAndLastLines() async throws {
        let (store, _) = try await TestSupport.store(["A", "B"])
        let scroll = TestSupport.canvas(for: store, height: 700)
        let normalTop = scroll.canvas.blockViews[0].frame.minY
        TestSupport.sync(scroll, store, typewriter: true)
        let top = scroll.canvas.blockViews[0].frame.minY
        #expect(top > normalTop && top >= 300)
        #expect(scroll.canvas.frame.height >= scroll.canvas.blockViews[1].frame.maxY + 300)
    }

    @Test func caretRectIsAvailableForCentring() async throws {
        let (store, _) = try await TestSupport.store(["One line", "Two"])
        let scroll = TestSupport.canvas(for: store)
        let view = scroll.canvas.blockViews[0]
        let rect = try #require(view.textView.rect(for: NSRange(location: 3, length: 0)))
        #expect(rect.height > 5 && rect.minX > 0)
        let word = try #require(view.textView.rect(for: NSRange(location: 4, length: 4)))
        #expect(word.width > 10)
    }

    @Test func findStepsThroughMatchesAndWraps() async throws {
        let (store, _) = try await TestSupport.store(["cat one", "no", "Cat two cat"])
        let clock = ManualClock()
        var doc = store.document
        doc.parked = [Block.withText("parked cat", at: clock.now(), origin: nil)]
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        store.showsParkedShelf = false
        store.showFind()
        store.findQuery = "cat"
        #expect(store.findMatches.count == 4)
        #expect(FindBar.status(query: "cat", count: 4, position: nil) == "4 matches")
        store.findNext()
        #expect(store.findCurrentPosition == 1)
        #expect(store.findReveal?.match.blockID == store.document.blocks[0].id)
        store.findNext(); store.findNext(); store.findNext()
        #expect(store.findCurrentPosition == 4 && store.showsParkedShelf)   // parked match opens the shelf
        store.findNext()
        #expect(store.findCurrentPosition == 1)                              // wraps
        store.findPrevious()
        #expect(store.findCurrentPosition == 4)
        #expect(FindBar.status(query: "cat", count: 4, position: 4) == "4 of 4")
    }

    @Test func findStartsFromTheCursor() async throws {
        let (store, _) = try await TestSupport.store(["cat", "dog", "cat"])
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        store.selection = NSRange(location: 1, length: 0)
        store.showFind()
        store.findQuery = "cat"
        store.findNext()
        #expect(store.findCurrent?.blockID == store.document.blocks[2].id)
    }

    @Test func closingFindSelectsTheCurrentMatch() async throws {
        let (store, _) = try await TestSupport.store(["the cat sat"])
        store.showFind()
        store.findQuery = "cat"
        store.findNext()
        store.closeFind()
        #expect(!store.isFindVisible && store.findMatches.isEmpty)
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[0].id,
                                                         selection: NSRange(location: 4, length: 3), editing: true))
    }

    @Test func findPrefillsFromSelection() async throws {
        let (store, _) = try await TestSupport.store(["the cat sat"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        store.selection = NSRange(location: 4, length: 3)
        store.showFind()
        #expect(store.findQuery == "cat")
    }

    @Test func findHighlightsFollowTyping() async throws {
        let (store, undo) = try await TestSupport.store(["cat cat"])
        let scroll = TestSupport.canvas(for: store)
        store.showFind()
        store.findQuery = "cat"
        TestSupport.sync(scroll, store)
        TestSupport.step(undo) { store.userEditedText("cat", blockID: store.document.blocks[0].id) }
        #expect(store.findMatches.count == 1)
        TestSupport.sync(scroll, store)   // must not crash on stale ranges
    }

    /// Highlights are rendering attributes, which don't redraw text already on screen.
    @Test func findHighlightsRedrawTheTextOnScreen() async throws {
        let (store, _) = try await TestSupport.store(["the cat sat"])
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        func canvas(in view: NSView) -> CanvasDocumentView? {
            (view as? CanvasDocumentView) ?? view.subviews.lazy.compactMap { canvas(in: $0) }.first
        }
        let block = try #require(canvas(in: scroll)?.blockViews.first)
        // Wait for the window to finish appearing (slower on a busy machine).
        var before = try onScreen(window), isStill = false
        for _ in 0..<20 where !isStill {
            try await Task.sleep(for: .milliseconds(250))
            let now = try onScreen(window)
            isStill = now == before
            before = now
        }
        #expect(isStill)                                        // nothing changes by itself
        block.setFindHighlights([NSRange(location: 4, length: 3)], current: nil)
        try await Task.sleep(for: .milliseconds(250))
        #expect(try onScreen(window) != before)
    }

    /// The window's pixels as the window server shows them. Rendering the views or layers
    /// ourselves would draw them afresh and hide a missing redraw. (The function is no longer
    /// in the SDK, but needs no screen access for the app's own windows.)
    private func onScreen(_ window: NSWindow) throws -> Data {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let including: UInt32 = 1 << 3, ignoreFraming: UInt32 = 1 << 0
        let image = unsafeBitCast(symbol, to: Capture.self)(.null, including, UInt32(window.windowNumber), ignoreFraming)
        return try #require(image?.takeRetainedValue().dataProvider?.data as Data?)
    }

    /// SwiftUI skips updates between equal colours: the outline kept a deselected row dark.
    @Test func colourTokensAreDistinct() {
        let tokens: [Color] = [.paper, .paperRaised, .paperSunken, .ink, .inkSecondary, .inkFaint, .hairline,
                               .blockFill, .activeBlockFill, .activeBlockStroke, .accent]
        #expect(Set(tokens).count == tokens.count)
        #expect(Color.ink == Color.ink)
    }

    @Test func textSizeSteps() {
        let prefs = Preferences.shared
        let saved = prefs.textSize
        defer { prefs.textSize = saved }
        prefs.textSize = Preferences.maxTextSize
        #expect(!prefs.canMakeTextBigger)
        prefs.makeTextBigger()
        #expect(prefs.textSize == Preferences.maxTextSize)
        prefs.makeTextSmaller()
        #expect(prefs.textSize == Preferences.maxTextSize - 1)
        prefs.resetTextSize()
        #expect(prefs.textSize == Preferences.defaultTextSize)
    }

    /// Renders focus mode with the find bar open when RENDER=1.
    @Test func renderFocusAndFind() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo) = try await TestSupport.store([
            "The morning was grey, and the harbour smelled of salt and diesel.",
            "She walked to the end of the pier where the boats were tied, counting them twice.",
            "Nobody came. The *harbour* master's window stayed dark until noon.",
        ])
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        TestSupport.step(undo) { store.toggleFocusMode() }
        store.showFind()
        store.findQuery = "the"
        store.findNext()
        store.findNext()
        let host = NSHostingViewFactory.make(store)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("focus-find.png"))
    }
}
