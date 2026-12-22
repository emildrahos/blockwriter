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

    @Test func headingsLookDifferentAndHaveNoVersions() async throws {
        let (store, _) = try await store(["a", "## One", "b"])
        let scroll = TestSupport.canvas(for: store)
        let views = scroll.canvas.blockViews
        #expect(views[1].isChapter && views[1].versionControl.isHidden && !views[0].versionControl.isHidden)
        #expect(views[1].style.font.pointSize > views[0].style.font.pointSize)
        #expect(views[1].textView.frame.width == views[0].textView.frame.width)
        #expect(views[1].frame.minY - views[0].frame.maxY > views[2].frame.minY - views[1].frame.maxY)

        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
        #expect(!store.canDuplicateFocusedBlock && !store.canMergeWithNext && !store.canMergeWithPrevious)
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        #expect(!store.canMergeWithNext)                                  // a heading is next
        store.newVersion(.duplicate, blockID: store.document.blocks[1].id)
        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
        store.toggleParkFocusedBlock()
        #expect(store.document.blocks[1].versions.count == 1 && store.document.parked.isEmpty)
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
        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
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
