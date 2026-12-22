import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store & canvas: parking, trash, notes, labels")
@MainActor
struct ShelfTests {
    @Test func parkToggleIsUndoable() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        let a = store.document.blocks[0].id, b = store.document.blocks[1].id
        store.focusDidChange(to: b, editing: true)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        #expect(store.texts == ["A"] && store.document.parked.map(\.id) == [b])
        #expect(store.focusRequest?.target.blockID == a)              // the last block: the one above
        #expect(undo.undoActionName == "Park Block")
        store.focusDidChange(to: b, editing: false)
        #expect(store.isFocusedBlockParked)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        #expect(store.focusRequest?.target.blockID == b)              // unparking keeps the focus
        #expect(store.texts == ["A", "B"])
        undo.undo()
        undo.undo()
        #expect(store.texts == ["A", "B"] && store.document.parked.isEmpty)
    }

    /// Parking keeps your place: the next block takes over the focus, without scrolling.
    @Test func parkingFocusesTheBlockThatTookItsPlace() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let ids = store.document.blocks.map(\.id)
        store.focusDidChange(to: ids[1], editing: true)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        #expect(store.focusRequest?.target == FocusTarget(blockID: ids[2], selection: nil, editing: true))
        #expect(store.focusRequest?.reveal == false)
        undo.undo()
        #expect(store.texts == ["A", "B", "C"] && store.focusRequest?.target.blockID == ids[1])
    }

    @Test func parkingLeavesACollapsedShelfCollapsed() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let ids = store.document.blocks.map(\.id)
        store.showsParkedShelf = false
        store.focusDidChange(to: ids[0], editing: false)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        #expect(!store.showsParkedShelf)
        store.focusDidChange(to: ids[1], editing: false)
        TestSupport.step(undo) { store.moveBlock(ids[1], to: .parked, at: 0) }     // drag and drop
        #expect(!store.showsParkedShelf && store.document.parked.count == 2)
        #expect(store.focusRequest?.target.blockID == ids[2])          // not the hidden block
        store.showsParkedShelf = true
        store.focusDidChange(to: ids[2], editing: false)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        #expect(store.showsParkedShelf)                               // an open shelf stays open
    }

    @Test func canvasShowsShelfBelowActiveBlocksDimmed() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: store.document.blocks[2].id, editing: false)
        TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.sync(scroll, store)
        let canvas = scroll.canvas
        #expect(canvas.activeViews.map(\.lastText) == ["A", "B"])
        #expect(canvas.parkedViews.map(\.lastText) == ["C"])
        #expect(!canvas.shelfHeader.isHidden)
        let parkedView = try #require(canvas.parkedViews.first)
        #expect(canvas.shelfHeader.frame.minY > canvas.activeViews.last!.frame.maxY)
        #expect(parkedView.frame.minY > canvas.shelfHeader.frame.maxY)
        #expect(parkedView.alphaValue < 1 && parkedView.isParked)

        store.showsParkedShelf = false                       // collapse
        TestSupport.sync(scroll, store)
        #expect(canvas.parkedViews.isEmpty && !canvas.shelfHeader.isHidden)
    }

    @Test func navigationIncludesOpenShelf() async throws {
        let (store, _) = try await TestSupport.store(["A"])
        let clock = ManualClock()
        var doc = store.document
        doc.parked = [Block.withText("P", at: clock.now(), origin: nil)]
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        store.focusAdjacentBlock(1)
        #expect(store.focusRequest?.target.blockID == store.document.parked[0].id)
        store.showsParkedShelf = false
        store.focusAdjacentBlock(1)
        #expect(store.navigationOrder.count == 1)
    }

    @Test func dragAcrossListsViaStore() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        TestSupport.step(undo) { store.moveBlock(store.document.blocks[0].id, to: .parked, at: 0) }
        #expect(store.texts == ["B"] && store.document.parked.map(\.currentVersion.text) == ["A"])
        #expect(undo.undoActionName == "Park Block")
        TestSupport.step(undo) { store.moveBlock(store.document.parked[0].id, to: .active, at: 0) }
        #expect(store.texts == ["A", "B"])
    }

    @Test func restoreFromTrashFocusesTheBlock() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        let a = store.document.blocks[0].id
        store.focusDidChange(to: a, editing: true)
        TestSupport.step(undo) { store.trashFocusedBlock() }
        TestSupport.step(undo) { store.restoreFromTrash(a) }
        #expect(store.texts == ["A", "B"] && store.document.trash.isEmpty)
        #expect(store.focusRequest?.target.blockID == a)
        undo.undo()
        #expect(store.texts == ["B"] && store.document.trash.count == 1)
    }

    @Test func emptyTrashDeletesAndClearsUndoHistory() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.step(undo) { store.trashFocusedBlock() }
        TestSupport.step(undo) { store.emptyTrash() }
        #expect(store.document.trash.isEmpty)
        // The history is dropped on the next turn of the main queue.
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(!undo.canUndo)
    }

    @Test func labelsAndNotes() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.setLabel(.plum) }
        #expect(store.focusedBlock?.label == .plum)
        TestSupport.step(undo) { store.userEditedNote("n", blockID: id) }
        // Follow-up keystrokes register nothing (in the app no undo group opens for them).
        store.userEditedNote("no", blockID: id)
        store.userEditedNote("note", blockID: id)
        #expect(store.focusedBlock?.note == "note")
        undo.undo()                                            // the whole burst of note typing
        #expect(store.focusedBlock?.note == "")
        #expect(store.focusedBlock?.label == .plum)
        undo.undo()
        #expect(store.focusedBlock?.label == nil)

        let scroll = TestSupport.canvas(for: store)
        TestSupport.step(undo) { store.setLabel(.sage) }
        TestSupport.step(undo) { store.userEditedNote("x", blockID: id) }
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews[0].presentation.label == .sage)
        #expect(scroll.canvas.blockViews[0].presentation.hasNote)
    }

    /// Renders the window with a shelf, label and note when RENDER=1.
    @Test func renderShelf() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo) = try await TestSupport.store([
            "The opening paragraph, settled after a few tries.",
            "A thought that is not needed right now.",
            "A closing line.",
            "Another idea for later.",
        ])
        let ids = store.document.blocks.map(\.id)
        TestSupport.step(undo) { store.setLabel(.sage, blockID: ids[0]) }
        TestSupport.step(undo) { store.userEditedNote("Check the date.", blockID: ids[0]) }
        TestSupport.step(undo) { store.newVersion(.duplicate, blockID: ids[0]) }
        TestSupport.step(undo) { store.newVersion(.duplicate, blockID: ids[0]) }
        TestSupport.step(undo) { store.moveBlock(ids[1], to: .parked, at: 0) }
        TestSupport.step(undo) { store.moveBlock(ids[3], to: .parked, at: 1) }
        TestSupport.step(undo) { store.setLabel(.clay, blockID: ids[3]) }
        store.focusDidChange(to: ids[2], editing: true)
        TestSupport.step(undo) { store.trashFocusedBlock() }
        store.focusDidChange(to: ids[0], editing: true)
        store.showsInspector = true
        SidebarView.trashInitiallyOpen = true
        defer { SidebarView.trashInitiallyOpen = false }
        let host = NSHostingViewFactory.make(store)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("window-m5a.png"))
    }
}

import SwiftUI

@MainActor
enum NSHostingViewFactory {
    static func make(_ store: DocumentStore) -> NSView {
        let host = NSHostingView(rootView: DocumentWindow(store: store))
        host.frame = NSRect(x: 0, y: 0, width: 1300, height: 680)
        return host
    }
}
