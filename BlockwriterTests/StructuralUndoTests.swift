import AppKit
import Foundation
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store: structural actions & undo")
@MainActor
struct StructuralUndoTests {
    @Test func splitIsOneUndoStepAndFocusesNewBlock() async throws {
        let (store, undo) = try await TestSupport.store(["Hello world"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        store.selection = NSRange(location: 5, length: 0)

        TestSupport.step(undo) { store.splitFocusedBlock() }
        #expect(store.texts == ["Hello", "world"])
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id,
                                                          selection: NSRange(location: 0, length: 0)))
        undo.undo()
        #expect(store.texts == ["Hello world"])
        #expect(store.focusRequest?.target.blockID == id)
        #expect(store.focusRequest?.target.selection == NSRange(location: 5, length: 0))
        undo.redo()
        #expect(store.texts == ["Hello", "world"])
    }

    @Test func duplicateBlockFocusesTheCopyAndUndoes() async throws {
        let (store, undo) = try await TestSupport.store(["Hello", "B"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        store.selection = NSRange(location: 2, length: 0)
        #expect(store.canDuplicateFocusedBlock)
        TestSupport.step(undo) { store.duplicateFocusedBlock() }
        #expect(store.texts == ["Hello", "Hello", "B"])
        #expect(undo.undoActionName == "Duplicate Block")
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id,
                                                          selection: NSRange(location: 2, length: 0)))
        undo.undo()
        #expect(store.texts == ["Hello", "B"] && store.focusRequest?.target.blockID == id)

        // Selected, not editing: the copy is selected too.
        store.focusDidChange(to: id, editing: false)
        TestSupport.step(undo) { store.duplicateFocusedBlock() }
        #expect(store.focusRequest?.target.editing == false)
    }

    @Test func splitWhenNotEditingSplitsAtEnd() async throws {
        let (store, undo) = try await TestSupport.store(["Hello"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        TestSupport.step(undo) { store.splitFocusedBlock() }
        #expect(store.texts == ["Hello", ""])
    }

    @Test func mergeUndoRestoresBothBlocksAndEmptiesTrash() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.step(undo) { store.mergeFocusedWithNext() }
        #expect(store.texts == ["A\n\nB", "C"])
        #expect(store.document.trash.count == 1)
        #expect(store.focusRequest?.target.selection == NSRange(location: 3, length: 0))
        undo.undo()
        #expect(store.texts == ["A", "B", "C"])
        #expect(store.document.trash.isEmpty)
    }

    @Test func mergeWithPreviousFromLowerBlock() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        #expect(store.canMergeWithPrevious && !store.canMergeWithNext)
        TestSupport.step(undo) { store.mergeFocusedWithPrevious() }
        #expect(store.texts == ["A\n\nB"])
    }

    @Test func backspaceTrashesASelectedBlockOncePerPress() async throws {
        let (store, _) = try await TestSupport.store(["A", "B", "C"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        func backspace(isRepeat: Bool = false) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "\u{7F}",
                                                      charactersIgnoringModifiers: "\u{7F}", isARepeat: isRepeat, keyCode: 51))
            scroll.canvas.keyDown(with: event)
        }
        try backspace()                                        // nothing focused
        #expect(store.texts == ["A", "B", "C"])
        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
        try backspace()
        #expect(store.texts == ["A", "C"] && store.document.trash.count == 1)
        let next = try #require(store.focusRequest?.target)
        #expect(next.blockID == store.document.blocks[1].id && !next.editing)
        store.focusDidChange(to: next.blockID, editing: false)
        try backspace(isRepeat: true)                          // key held down
        #expect(store.texts == ["A", "C"])
        store.toggleReadMode()
        try backspace()
        #expect(store.texts == ["A", "C"])
    }

    /// While editing, Backspace only deletes text, even in an empty block.
    @Test func backspaceWhileEditingKeepsTheBlock() async throws {
        let (store, _) = try await TestSupport.store(["A", "B"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let textView = scroll.canvas.blockViews[1].textView
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        for _ in 0..<2 { textView.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        #expect(store.texts == ["A", ""] && store.document.trash.isEmpty)
    }

    @Test func trashAndUndo() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let b = store.document.blocks[1].id
        store.focusDidChange(to: b, editing: true)
        TestSupport.step(undo) { store.trashFocusedBlock() }
        #expect(store.texts == ["A", "C"])
        #expect(store.focusRequest?.target.blockID == store.document.blocks[1].id)   // "C" took its place
        undo.undo()
        #expect(store.texts == ["A", "B", "C"])
        #expect(store.focusRequest?.target.blockID == b)
    }

    @Test func moveUpDownAndUndo() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        store.focusDidChange(to: store.document.blocks[2].id, editing: true)
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        #expect(store.texts == ["C", "A", "B"])
        undo.undo()
        #expect(store.texts == ["A", "C", "B"])
        undo.undo()
        #expect(store.texts == ["A", "B", "C"])
        #expect(!undo.canUndo)
    }

    @Test func noOpMoveRegistersNoUndo() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        #expect(undo.undoActionName.isEmpty)
        #expect(store.texts == ["A", "B"])
    }

    @Test func dragMove() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        TestSupport.step(undo) { store.moveBlock(store.document.blocks[0].id, toOffset: 3) }
        #expect(store.texts == ["B", "C", "A"])
        undo.undo()
        #expect(store.texts == ["A", "B", "C"])
    }

    @Test func typingAndStructureInterleaveCorrectly() async throws {
        let (store, undo) = try await TestSupport.store(["One"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.userEditedText("One two", blockID: id) }
        store.selection = NSRange(location: 3, length: 0)
        TestSupport.step(undo) { store.splitFocusedBlock() }
        let second = store.document.blocks[1].id
        store.focusDidChange(to: second, editing: true)
        TestSupport.step(undo) { store.userEditedText("two!", blockID: second) }
        #expect(store.texts == ["One", "two!"])

        undo.undo(); #expect(store.texts == ["One", "two"])
        undo.undo(); #expect(store.texts == ["One two"])
        undo.undo(); #expect(store.texts == ["One"])
        undo.redo(); undo.redo(); undo.redo()
        #expect(store.texts == ["One", "two!"])
    }

    @Test func insertBlockAt() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B"])
        TestSupport.step(undo) { store.insertBlock(at: 1) }
        #expect(store.texts == ["A", "", "B"])
        #expect(store.focusRequest?.target.blockID == store.document.blocks[1].id)
        undo.undo()
        #expect(store.texts == ["A", "B"])
    }

    @Test func pristineBlockIsRemovedWhenFocusLeaves() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        let a = store.document.blocks[0].id
        store.focusDidChange(to: a, editing: true)
        store.selection = NSRange(location: 1, length: 0)
        TestSupport.step(undo) { store.splitFocusedBlock() }      // at end → empty block
        let empty = store.document.blocks[1].id
        store.focusDidChange(to: empty, editing: true)
        store.focusDidChange(to: a, editing: true)
        #expect(store.texts == ["A"])
        // Undo of the split still works on the cleaned-up document.
        undo.undo()
        #expect(store.texts == ["A"])
        #expect(store.document.blocks.count == 1)
    }

    @Test func typedBlockSurvivesFocusLoss() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        let a = store.document.blocks[0].id
        store.focusDidChange(to: a, editing: true)
        store.selection = NSRange(location: 1, length: 0)
        TestSupport.step(undo) { store.splitFocusedBlock() }
        let b = store.document.blocks[1].id
        store.focusDidChange(to: b, editing: true)
        TestSupport.step(undo) { store.userEditedText("x", blockID: b) }
        store.focusDidChange(to: a, editing: true)
        #expect(store.texts == ["A", "x"])
    }

    @Test func navigationMovesFocusToBlockEnd() async throws {
        let (store, _) = try await TestSupport.store(["A", "B"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        store.focusAdjacentBlock(1)
        #expect(store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id, selection: nil))
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        let before = store.focusRequest?.token
        store.focusAdjacentBlock(1)                                    // at the end: nothing
        #expect(store.focusRequest?.token == before)
    }

    /// After the focus is cleared, ↑ / ↓ first return to the block that had it.
    @Test(arguments: [-1, 1]) func arrowsResumeAtTheLastFocusedBlock(delta: Int) async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C", "D"])
        let ids = store.document.blocks.map(\.id)
        store.focusDidChange(to: ids[1], editing: false)
        store.focusDidChange(to: nil, editing: false)
        store.focusAdjacentBlock(delta, editing: false)
        #expect(store.focusRequest?.target == FocusTarget(blockID: ids[1], selection: nil, editing: false))
        #expect(store.focusRequest?.reveal == true)

        // The block is gone by then: the one now in its place.
        TestSupport.step(undo) { store.trash(blockID: ids[1]) }
        store.focusDidChange(to: nil, editing: false)
        store.focusAdjacentBlock(delta, editing: false)
        #expect(store.focusRequest?.target.blockID == ids[2])
    }

    @Test func arrowsWithoutAnyEarlierFocusStartAtTheEnds() async throws {
        let (store, _) = try await TestSupport.store(["A", "B", "C"])
        store.focusAdjacentBlock(1, editing: false)
        #expect(store.focusRequest?.target.blockID == store.document.blocks[0].id)
        store.focusAdjacentBlock(-1, editing: false)
        #expect(store.focusRequest?.target.blockID == store.document.blocks[2].id)
    }

    @Test func escAndReturnToggleEditing() async throws {
        let (store, _) = try await TestSupport.store(["A"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        store.leaveEditing()
        #expect(store.focusRequest?.target == FocusTarget(blockID: id, selection: nil, editing: false))
        store.focusDidChange(to: id, editing: false)
        store.enterEditing()
        #expect(store.focusRequest?.target.editing == true)
    }

    @Test func savedSnapshotLeavesOutPristineBlocks() async throws {
        let (store, undo) = try await TestSupport.store(["A"])
        TestSupport.step(undo) { store.insertBlock(at: 1) }
        let snapshot = try await store.snapshot(contentType: .blockwriterDocument)
        #expect(snapshot.document.blocks.count == 1)
    }
}
