import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store & canvas: chapters")
@MainActor
struct ChapterStoreTests {
    /// "## X" items become chapters.
    func store(_ items: [String], groupsByEvent: Bool = false) async throws -> (DocumentStore, UndoManager) {
        let (store, undo) = try await TestSupport.store(["x"], groupsByEvent: groupsByEvent)
        let doc = WritingDocument.imported(text: items.joined(separator: "\n\n"), clock: ManualClock())
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        return (store, undo)
    }

    @Test func newChapterStartsAtTheSelectedBlockOrBelowTheCursorAtTheEnd() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        let b = store.document.blocks[1].id
        store.focusDidChange(to: b, editing: false)                       // selected: above it
        TestSupport.step(undo) { store.newChapter() }
        #expect(store.texts == ["A", "", "B"] && store.document.blocks[1].isChapter)
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id, selection: nil))
        #expect(undo.undoActionName == "New Chapter")
        undo.undo()
        #expect(store.texts == ["A", "B"])

        store.focusDidChange(to: b, editing: true)
        store.selection = NSRange(location: 1, length: 0)                 // typing at the end: below it
        TestSupport.step(undo) { store.newChapter() }
        #expect(store.texts == ["A", "B", ""] && store.document.blocks[2].isChapter)
        undo.undo()
        store.focusDidChange(to: nil, editing: false)                     // no focus: at the end
        TestSupport.step(undo) { store.newChapter() }
        #expect(store.document.blocks.last?.isChapter == true)
    }

    @Test func returnInATitleGoesToTheFirstBlock() async throws {
        let (store, _) = try await store(["## One", "a", "## Two"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        func pressReturn(in index: Int) {
            let view = scroll.canvas.blockViews[index]
            window.makeFirstResponder(view.textView)
            view.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        pressReturn(in: 0)
        #expect(store.texts == ["One", "a", "Two"])
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id, selection: NSRange(location: 0, length: 0)))
        pressReturn(in: 2)                                                // empty chapter: a new block
        #expect(store.texts == ["One", "a", "Two", ""] && !store.document.blocks[3].isChapter)
    }

    @Test func titlesStayOnOneLine() async throws {
        let (store, _) = try await store(["## One", "a"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let view = scroll.canvas.blockViews[0]
        window.makeFirstResponder(view.textView)
        view.textView.insertText(" and\ntwo\r\nthree", replacementRange: NSRange(location: 3, length: 0))
        #expect(store.texts[0] == "One and two three")
        #expect(view.text == "One and two three")
    }

    @Test func headingsLookDifferentAndHaveVersions() async throws {
        let (store, undo) = try await store(["a", "## One", "b"])
        let scroll = TestSupport.canvas(for: store)
        let views = scroll.canvas.blockViews
        #expect(views[1].isChapter && !views[1].versionControl.isHidden)
        #expect(views[1].style.font.pointSize > views[0].style.font.pointSize)
        #expect(views[1].textView.frame.width == views[0].textView.frame.width)
        #expect(views[1].frame.minY - views[0].frame.maxY > views[2].frame.minY - views[1].frame.maxY)

        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
        #expect(!store.canDuplicateFocusedBlock && !store.canMergeWithNext && !store.canMergeWithPrevious)
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        #expect(!store.canMergeWithNext)                                  // a heading is next
        let title = store.document.blocks[1].id
        store.focusDidChange(to: title, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.userEditedText("Uno", blockID: title) }
        TestSupport.sync(scroll, store)
        #expect(views[1].text == "Uno" && views[1].versionControl.title == "v2 / 2")
        #expect(views[1].presentation.reference?.text == "One")
        // The eye button and the version control don't overlap.
        let button = try #require(views[1].chapterButton)
        #expect(button.frame.maxX <= views[1].versionControl.frame.minX)
        store.focusDidChange(to: title, editing: false)
        store.toggleParkFocusedBlock()
        #expect(store.document.parked.isEmpty)
    }

    @Test func draggedChaptersLandBetweenChapters() async throws {
        let (store, undo) = try await store(["intro", "## One", "a", "b", "## Two", "c"])
        let scroll = TestSupport.canvas(for: store)
        let views = scroll.canvas.blockViews
        let two = store.document.blocks[4].id
        let target = try #require(scroll.canvas.dropTarget(at: NSPoint(x: 0, y: views[2].frame.minY), dragging: two))
        #expect(target.index == 1 && target.y < views[1].frame.minY)      // the indicator shows the real place
        let text = try #require(scroll.canvas.dropTarget(at: NSPoint(x: 0, y: views[2].frame.minY), dragging: store.document.blocks[5].id))
        #expect(text.index == 2)
        TestSupport.step(undo) { store.moveBlock(two, to: target.list, at: target.index) }
        #expect(store.texts == ["intro", "Two", "c", "One", "a", "b"])
        #expect(undo.undoActionName == "Move Chapter")
        undo.undo()
        #expect(store.texts == ["intro", "One", "a", "b", "Two", "c"])

        let c = store.document.blocks[5].id
        TestSupport.step(undo) { store.moveBlock(c, to: .parked, at: 0) }
        TestSupport.sync(scroll, store)
        let shelf = NSPoint(x: 0, y: scroll.canvas.shelfHeader.frame.maxY + 5)
        #expect(scroll.canvas.dropTarget(at: shelf, dragging: two) == nil)
        #expect(scroll.canvas.dropTarget(at: shelf, dragging: c)?.list == .parked)
    }

    @Test func outlineRowsFollowClosedChapters() async throws {
        let (store, _) = try await store(["intro", "## One", "a", "b", "## Two", "c"])
        let blocks = store.document.blocks
        let open = Outline(blocks, collapsed: [])
        #expect(open.rows.map(\.index) == [0, 1, 2, 3, 4, 5])
        #expect(open.rows.map(\.isInChapter) == [false, false, true, true, false, true])
        #expect(open.rows[1].chapterCount == 2)
        let closed = Outline(blocks, collapsed: [blocks[1].id])
        #expect(closed.rows.map(\.index) == [0, 1, 4, 5])
        #expect(closed.rows[1].hiddenIDs == [blocks[2].id, blocks[3].id] && closed.rows[1].chapterCount == 2)
        #expect(closed.documentIndex(forRow: 2) == 4)                     // under the closed heading: its end
        #expect(closed.documentIndex(forRow: 4) == 6)
    }

    @Test func readModeShowsTitlesAsHeadings() async throws {
        let (store, _) = try await store(["a", "## The *One*", "b"])
        let style = TextStyle(typeface: .sans, size: 15)
        let text = ReadModeScrollView.render(store.document.finalCopyItems, style: style)
        #expect(text.string == "a\n\nThe One\n\nb")
        let title = (text.string as NSString).range(of: "The")
        let font = try #require(text.attribute(.font, at: title.location, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == style.chapterHeading.size)
    }

    // MARK: Floating title

    static let long = String(repeating: "Some words that wrap over a few lines. ", count: 14)

    @Test func titleFloatsWhileItsChapterIsOnScreen() async throws {
        let (store, _) = try await store(["intro " + Self.long, "## The *One*", Self.long, Self.long, Self.long,
                                          "## Two", Self.long, Self.long, Self.long, Self.long])
        let scroll = TestSupport.canvas(for: store, height: 300)
        let views = scroll.canvas.blockViews, label = scroll.chapterTitle
        func scrollTo(_ y: CGFloat) { scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: y)) }
        func labelInCanvas() -> NSRect { scroll.canvas.convert(label.frame, from: scroll) }

        #expect(!label.isShown)                                           // above the first chapter
        scrollTo(views[1].frame.minY)
        #expect(!label.isShown)                                           // the heading itself is visible
        scrollTo(views[1].frame.maxY + 1)
        #expect(label.isShown && label.title == "The One")
        let resting = label.frame
        #expect(labelInCanvas().maxX <= views[1].frame.minX && resting.minX >= 0)
        scrollTo(views[3].frame.minY)
        #expect(label.isShown && label.frame == resting)                  // stands still
        scrollTo(views[4].frame.maxY - 20)
        #expect(label.isShown && labelInCanvas().maxY == views[4].frame.maxY)   // pushed out by the chapter's end
        scrollTo(views[5].frame.minY)
        #expect(!label.isShown)
        scrollTo(views[6].frame.minY + 10)
        #expect(label.isShown && label.title == "Two")

        label.onClick?()                                                  // back to the start of the chapter
        #expect(scroll.contentView.bounds.contains(views[5].frame.insetBy(dx: 300, dy: 0)) && !label.isShown)
    }

    @Test(arguments: [500, 700, 1000, 1800] as [CGFloat]) func marginAlwaysHoldsTheTitle(width: CGFloat) async throws {
        let (store, _) = try await store(["## A rather long chapter title that needs several lines", "a"])
        var full = TextStyle(typeface: .sans, size: 15)
        full.blockWidth = .full
        let scroll = TestSupport.canvas(for: store, width: width)
        for style in [TextStyle(typeface: .sans, size: 15), full] {
            TestSupport.sync(scroll, store, style: style)
            let frame = scroll.canvas.blockViews[1].frame
            #expect(frame.minX >= CanvasDocumentView.chapterTitleMargin)
            #expect(frame.maxX <= max(width, CanvasDocumentView.chapterTitleMargin + BlockView.width(forColumn: 120)))
        }
        let size = FloatingChapterTitle.size(of: "A rather long chapter title that needs several lines", width: 120)
        #expect(size.width <= 120 && size.height > 30)
        let endless = FloatingChapterTitle.size(of: Self.long, width: 120)
        #expect(endless.height < 100)                                     // at most five lines
    }

    // MARK: Showing one chapter

    /// intro · One: a, b · Two: c, d · parked: p
    func twoChapters() async throws -> (DocumentStore, UndoManager, [String: UUID]) {
        let (store, undo) = try await store(["intro", "## One", "a", "b", "## Two", "c", "d", "p"])
        var ids: [String: UUID] = [:]
        for block in store.document.blocks { ids[block.currentVersion.text] = block.id }
        TestSupport.step(undo) { store.moveBlock(ids["p"]!, to: .parked, at: 0) }
        return (store, undo, ids)
    }

    @Test func oneChapterFillsTheCanvas() async throws {
        let (store, undo, ids) = try await twoChapters()
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: ids["a"], editing: true)
        store.toggleShownChapter()
        TestSupport.sync(scroll, store)
        let canvas = scroll.canvas
        #expect(canvas.blockViews.map(\.lastText) == ["One", "a", "b"])
        #expect(canvas.shelfHeader.isHidden && !canvas.wholeDocumentButton.isHidden && canvas.blockViews[0].isShownAlone)
        #expect(store.focusRequest?.target.blockID == ids["a"])           // the cursor stays
        #expect(store.document.blocks.count == 7 && !undo.canRedo)        // only the view changes

        // Drops map to document positions, below the heading.
        let top = try #require(canvas.dropTarget(at: .zero, dragging: ids["b"]))
        #expect(top.index == 2)
        let bottom = try #require(canvas.dropTarget(at: NSPoint(x: 0, y: 5000), dragging: ids["a"]))
        #expect(bottom.index == 4)
        #expect(canvas.dropTarget(at: .zero, dragging: ids["One"]) == nil)

        store.toggleShownChapter()
        TestSupport.sync(scroll, store)
        #expect(canvas.activeViews.count == 7 && canvas.wholeDocumentButton.isHidden && !canvas.shelfHeader.isHidden)
    }

    @Test func actionsStayInsideTheShownChapter() async throws {
        let (store, undo, ids) = try await twoChapters()
        store.toggleShownChapter(ids["One"])
        #expect(store.focusRequest?.target == FocusTarget(blockID: ids["One"]!, selection: nil, editing: false))
        store.focusDidChange(to: ids["a"], editing: false)
        store.moveFocusedBlock(by: -1)                                    // not above the heading
        store.focusDidChange(to: ids["b"], editing: false)
        store.moveFocusedBlock(by: 1)                                     // not into Two
        let before = store.focusRequest?.token
        store.focusAdjacentBlock(1)                                       // nor the focus
        #expect(store.texts == ["intro", "One", "a", "b", "Two", "c", "d"] && store.focusRequest?.token == before)
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        #expect(store.texts == ["intro", "One", "b", "a", "Two", "c", "d"])

        store.focusDidChange(to: ids["a"], editing: false)
        TestSupport.step(undo) { store.trashFocusedBlock() }              // the last one: the focus goes up
        #expect(store.focusRequest?.target.blockID == ids["b"] && store.shownChapterID == ids["One"])
        store.focusDidChange(to: nil, editing: false)
        TestSupport.step(undo) { store.insertBlockBelowFocused() }        // no focus: end of the chapter
        #expect(store.texts == ["intro", "One", "b", "", "Two", "c", "d"] && store.shownChapterID == ids["One"])
    }

    @Test func goingElsewhereShowsThatChapterOrEverything() async throws {
        let (store, undo, ids) = try await twoChapters()
        store.toggleShownChapter(ids["One"])
        store.focusBlock(ids["c"]!)                                       // outline click
        #expect(store.shownChapterID == ids["Two"])
        store.showFind()
        store.findQuery = "One"
        store.findNext()
        #expect(store.shownChapterID == ids["One"])
        store.focusBlock(ids["p"]!)                                       // parked: no chapter
        #expect(store.shownChapterRange == nil)
        store.toggleShownChapter(ids["Two"])
        store.focusBlock(ids["intro"]!)
        #expect(store.shownChapterRange == nil)

        store.toggleShownChapter(ids["Two"])
        store.focusDidChange(to: ids["Two"], editing: false)
        TestSupport.step(undo) { store.trashFocusedBlock() }              // its heading is gone
        #expect(store.shownChapterRange == nil && store.canvasBlocks.count == 6)
        store.focusDidChange(to: ids["d"], editing: false)
        store.toggleShownChapter()
        #expect(store.canvasBlocks.map(\.currentVersion.text) == ["One", "a", "b", "c", "d"])
        TestSupport.step(undo) { store.newChapter() }                     // starts at d: shows the new one
        #expect(store.canvasBlocks.map(\.currentVersion.text) == ["", "d"])
    }

    @Test func draggingTheFocusedBlockOutKeepsAVisibleFocus() async throws {
        let (store, undo, ids) = try await twoChapters()
        store.toggleShownChapter(ids["One"])
        store.focusDidChange(to: ids["b"], editing: false)
        TestSupport.step(undo) { store.moveBlock(ids["b"]!, to: .active, at: 7) }   // in the outline
        #expect(store.texts == ["intro", "One", "a", "Two", "c", "d", "b"])
        #expect(store.focusRequest?.target.blockID == ids["a"] && store.shownChapterID == ids["One"])
    }

    /// Renders the floating title and the one-chapter view when RENDER=1.
    @Test func renderFloatingTitle() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let text = String(repeating: "The harbour was grey that morning, and the gulls had gone quiet. ", count: 5)
        let (store, _) = try await store(["## A morning in the harbour, before the fog", text, text, text, "## Noon", text])
        for (name, width) in [("floating", 1100.0), ("floating-narrow", 640), ("one-chapter", 1100)] {
            if name == "one-chapter" { store.toggleShownChapter(store.document.blocks[4].id) }
            let scroll = TestSupport.canvas(for: store, width: width, height: 560)
            let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = scroll
            if name != "one-chapter" { scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: 190)) }
            scroll.layoutSubtreeIfNeeded()
            let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
        }
    }

    /// Renders the window with chapters when RENDER=1.
    @Test func renderChapters() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo) = try await store([
            "A few lines before the first chapter.",
            "## The harbour", "The harbour was grey that morning, and the gulls had gone quiet.",
            "She counted the **boats** twice. Nobody came to the *pier*.",
            "## By noon the fog had lifted", "The bay was empty.",
        ])
        TestSupport.step(undo) { store.focusDidChange(to: nil, editing: false); store.newChapter() }
        let title = store.document.blocks[1].id
        TestSupport.step(undo) { store.newVersion(.duplicate, blockID: title) }
        TestSupport.step(undo) { store.userEditedText("The harbour at dawn", blockID: title) }
        store.focusDidChange(to: title, editing: true)
        store.showsInspector = true
        for (name, read) in [("chapters", false), ("chapters-read", true)] {
            if read { store.toggleReadMode() }
            let host = NSHostingViewFactory.make(store)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
        }
    }
}
