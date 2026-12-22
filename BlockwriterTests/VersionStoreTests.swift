import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store: versions")
@MainActor
struct VersionStoreTests {
    @Test func newBlankVersionIsOneUndoStepAndFocusesTheBlock() async throws {
        let (store, undo) = try await TestSupport.store(["Draft"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.blank) }
        let block = try #require(store.document.block(id: id))
        #expect(block.versions.count == 2 && block.currentVersion.text.isEmpty)
        #expect(store.focusRequest?.target == FocusTarget(blockID: id, selection: nil))
        #expect(undo.undoActionName == "New Blank Version")
        undo.undo()
        #expect(store.document.block(id: id)?.versions.count == 1)
        undo.redo()
        #expect(store.document.block(id: id)?.versions.count == 2)
    }

    @Test func switchingIsUndoableAndKeepsSelectionMode() async throws {
        let (store, undo) = try await TestSupport.store(["Draft"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        store.focusDidChange(to: id, editing: false)
        #expect(store.canSwitchFocusedVersion(by: -1) && !store.canSwitchFocusedVersion(by: 1))
        TestSupport.step(undo) { store.switchFocusedVersion(by: -1) }
        #expect(store.focusedBlock?.currentVersion.number == 1)
        #expect(store.focusRequest?.target.editing == false)
        undo.undo()
        #expect(store.focusedBlock?.currentVersion.number == 2)
    }

    @Test func typingAfterNewVersionIsSeparateUndoStep() async throws {
        let (store, undo) = try await TestSupport.store(["Draft"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.userEditedText("Draft!", blockID: id) }
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.userEditedText("Draft! again", blockID: id) }
        #expect(store.focusedBlock?.versions.map(\.text) == ["Draft!", "Draft! again"])
        undo.undo()   // typing in v2
        #expect(store.focusedBlock?.versions.map(\.text) == ["Draft!", "Draft!"])
        undo.undo()   // new version
        #expect(store.focusedBlock?.versions.count == 1)
        #expect(store.focusedBlock?.currentVersion.text == "Draft!")
    }

    @Test func referenceTogglesAndPinsAreUndoable() async throws {
        let (store, undo) = try await TestSupport.store(["Draft"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        let v1 = try #require(store.focusedBlock?.currentVersionID)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.toggleReference() }
        #expect(store.focusedBlock?.showsReference == false)
        TestSupport.step(undo) { store.pinReference(v1, blockID: id) }
        #expect(store.focusedBlock?.referenceVersionID == v1)
        #expect(store.focusedBlock?.showsReference == true)       // pinning shows it
        TestSupport.step(undo) { store.toggleHideAllReferences() }
        #expect(store.document.settings.hideAllReferences)
        undo.undo()
        undo.undo()
        #expect(store.focusedBlock?.referenceVersionID == nil)
        #expect(store.focusedBlock?.showsReference == false)
    }

    @Test func newVersionOnPristineBlockIsIgnored() async throws {
        let store = DocumentStore(clock: ManualClock())     // one pristine empty block
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.blank) }
        #expect(store.focusedBlock?.versions.count == 1)
        #expect(undo.undoActionName.isEmpty)
    }
}

@Suite("Canvas: versions")
@MainActor
struct VersionCanvasTests {
    @Test func referenceAppearsBelowTextAndGrowsTheBlock() async throws {
        let (store, undo) = try await TestSupport.store(["First draft of a thought."])
        let id = store.document.blocks[0].id
        let scroll = TestSupport.canvas(for: store)
        let view = scroll.canvas.blockViews[0]
        let before = view.frame.height
        #expect(view.referenceTextView.isHidden)

        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.blank) }
        TestSupport.sync(scroll, store)
        #expect(view.text.isEmpty)
        #expect(!view.referenceTextView.isHidden)
        #expect(view.referenceTextView.string == "First draft of a thought.")
        #expect(!view.referenceTextView.isEditable && view.referenceTextView.isSelectable)
        #expect(view.referenceTextView.frame.minY > view.textView.frame.maxY)
        #expect(view.frame.height > before)
        #expect(view.presentation.versionNumber == 2 && view.presentation.versionCount == 2)
        #expect(view.versionControl.title == "v2 / 2")
        #expect(view.versionControl.alphaValue == 1)                       // focused → visible
        #expect(view.versionControl.frame.minX >= view.blockArea.maxX)     // in the right margin
        #expect(view.versionControl.frame.maxX <= view.bounds.maxX)

        TestSupport.step(undo) { store.toggleHideAllReferences() }
        TestSupport.sync(scroll, store)
        #expect(view.referenceTextView.isHidden)
        #expect(view.frame.height == before)
    }

    @Test func commandArrowsSwitchVersionsOfASelectedBlock() async throws {
        let (store, _) = try await TestSupport.store(["One"])
        let id = store.document.blocks[0].id
        let scroll = TestSupport.canvas(for: store)
        let undo = UndoManager()               // groups by event, like the app
        store.undoManager = undo
        store.focusDidChange(to: id, editing: true)
        undo.groupsByEvent = false
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        undo.groupsByEvent = true
        store.focusDidChange(to: id, editing: false)          // Esc
        func press(_ keyCode: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                                      isARepeat: false, keyCode: keyCode))
            scroll.canvas.keyDown(with: event)
        }
        try press(123)                                        // ←
        #expect(store.focusedBlock?.currentVersion.number == 1)
        #expect(store.focusRequest?.target.editing == false)  // stays selected, not editing
        try press(123)                                        // already first: no change
        #expect(store.focusedBlock?.currentVersion.number == 1)
        try press(124)                                        // →
        #expect(store.focusedBlock?.currentVersion.number == 2)
    }

    @Test func clickingOutsideBlocksClearsFocus() async throws {
        let (store, _) = try await TestSupport.store(["One", "Two"])
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let view = scroll.canvas.blockViews[0]
        window.makeFirstResponder(view.textView)
        #expect(store.focusedBlockID == view.blockID && store.isEditing)
        scroll.canvas.clearFocus()
        #expect(store.focusedBlockID == nil && !store.isEditing)
        #expect(window.firstResponder === scroll.canvas)
        #expect(scroll.canvas.blockViews.allSatisfy { $0.focusState == .none })
    }

    @Test func firstClickSelectsSecondClickEdits() async throws {
        let (store, _) = try await TestSupport.store(["One", "Two"])
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        scroll.canvas.clearFocus()
        TestSupport.sync(scroll, store)
        let view = scroll.canvas.blockViews[1]
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(view.textView.usesArrowCursor)                 // arrow, not I-beam, before selecting
        // First click on the text of an unfocused block: selected, no cursor.
        view.textView.mouseDown(with: click)
        #expect(store.focusedBlockID == view.blockID && !store.isEditing)
        #expect(window.firstResponder === scroll.canvas)
        TestSupport.sync(scroll, store)
        #expect(view.focusState == .selected)
        #expect(!view.textView.usesArrowCursor)                // now a click places the cursor
        // Second click (in the padding of the now-selected block): editing.
        view.mouseDown(with: click)
        #expect(store.isEditing && window.firstResponder === view.textView)
    }

    @Test func secondEscapeClearsFocus() async throws {
        let (store, _) = try await TestSupport.store(["One", "Two"])
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let view = scroll.canvas.blockViews[0]
        window.makeFirstResponder(view.textView)
        view.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))   // Esc: leave editing
        #expect(store.focusRequest?.target.editing == false)
        store.focusDidChange(to: view.blockID, editing: false)
        window.makeFirstResponder(scroll.canvas)
        let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        scroll.canvas.keyDown(with: esc)                                           // Esc again: defocus
        #expect(store.focusedBlockID == nil && !store.isEditing)
    }

    @Test func onlyTheBlockUnderThePointerIsHovered() async throws {
        let (store, undo) = try await TestSupport.store(["One", "Two", "Three"])
        let scroll = TestSupport.canvas(for: store)
        let canvas = scroll.canvas
        let views = canvas.blockViews
        canvas.updateHover(at: NSPoint(x: views[0].frame.midX, y: views[0].frame.midY))
        #expect(views.map(\.isHovered) == [true, false, false])
        canvas.updateHover(at: NSPoint(x: views[2].frame.midX, y: views[2].frame.midY))
        #expect(views.map(\.isHovered) == [false, false, true])
        // Blocks move under a still pointer: the hover follows (no stale hovered blocks).
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.step(undo) { store.insertBlockBelowFocused() }
        TestSupport.sync(scroll, store)
        #expect(canvas.blockViews.filter(\.isHovered).count <= 1)
        canvas.updateHover(at: nil)                                   // pointer left the canvas
        #expect(canvas.blockViews.allSatisfy { !$0.isHovered })
    }

    @Test func sidebarClickSelectsThenEdits() async throws {
        let (store, _) = try await TestSupport.store(["One", "Two"])
        let id = store.document.blocks[1].id
        store.focusBlock(id)
        #expect(store.focusRequest?.target.blockID == id && store.focusRequest?.target.editing == false)
        store.focusDidChange(to: id, editing: false)
        store.focusBlock(id)
        #expect(store.focusRequest?.target.editing == true)
    }

    @Test func selectionIsClearedWhenABlockLosesFocus() async throws {
        let (store, _) = try await TestSupport.store(["One two", "Three"])
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let first = scroll.canvas.blockViews[0]
        window.makeFirstResponder(first.textView)
        first.textView.setSelectedRange(NSRange(location: 4, length: 3))
        window.makeFirstResponder(scroll.canvas.blockViews[1].textView)
        #expect(first.textView.selectedRange() == NSRange(location: 4, length: 0))
        // No second (inactive) cursor left in the block that lost focus.
        let indicators = first.textView.subviews.compactMap { $0 as? NSTextInsertionIndicator }
        #expect(indicators.allSatisfy { $0.isHidden || $0.displayMode == .hidden })
    }

    @Test func referenceIsHiddenWhenTheBlockIsNotBeingEdited() async throws {
        let (store, undo) = try await TestSupport.store(["One", "Other"])
        let id = store.document.blocks[0].id
        let scroll = TestSupport.canvas(for: store)
        let view = scroll.canvas.blockViews[0]
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.sync(scroll, store)
        #expect(!view.referenceTextView.isHidden)

        store.focusDidChange(to: id, editing: false)               // Esc: selected, not editing
        TestSupport.sync(scroll, store)
        #expect(view.referenceTextView.isHidden)

        store.focusDidChange(to: store.document.blocks[1].id, editing: true)   // another block
        TestSupport.sync(scroll, store)
        #expect(view.referenceTextView.isHidden)

        store.focusDidChange(to: id, editing: true)
        TestSupport.sync(scroll, store)
        #expect(!view.referenceTextView.isHidden)
    }

    @Test func versionControlSitsInTheRightMarginFromTheFirstLayout() async throws {
        let (store, _) = try await TestSupport.store(["One", "Two"])
        let scroll = TestSupport.canvas(for: store)
        for view in scroll.canvas.blockViews {
            #expect(view.versionControl.frame.minX >= view.blockArea.maxX)
            #expect(view.versionControl.frame.maxX <= view.bounds.maxX)
        }
    }

    @Test func switchingVersionShowsItsText() async throws {
        let (store, undo) = try await TestSupport.store(["One"])
        let id = store.document.blocks[0].id
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.userEditedText("One, rewritten", blockID: id) }
        TestSupport.sync(scroll, store)
        let view = scroll.canvas.blockViews[0]
        #expect(view.text == "One, rewritten")
        #expect(view.referenceTextView.string == "One")
        TestSupport.step(undo) { store.switchFocusedVersion(by: -1) }
        TestSupport.sync(scroll, store)
        #expect(view.text == "One")
        #expect(view.referenceTextView.string == "One, rewritten")   // v1 → reference is v2
    }

    @Test func typingIntoNewVersionThroughTheTextView() async throws {
        let (store, _) = try await TestSupport.store(["One"], groupsByEvent: true)
        let id = store.document.blocks[0].id
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let view = scroll.canvas.blockViews[0]
        window.makeFirstResponder(view.textView)
        store.newVersion(.blank)
        TestSupport.sync(scroll, store)
        view.textView.insertText("Two", replacementRange: view.textView.selectedRange())
        let block = try #require(store.document.block(id: id))
        #expect(block.versions.map(\.text) == ["One", "Two"])
        #expect(block.currentVersion.firstEditedAt != nil)
    }

    @Test func versionMenuListsVersionsAndActions() async throws {
        let (store, undo) = try await TestSupport.store(["One"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        let menu = try #require(VersionMenu.make(for: id, store: store))
        let titles = menu.items.map(\.title)
        #expect(titles[0].hasPrefix("v2") && titles[1].hasPrefix("v1"))
        #expect(menu.items[0].state == .on)
        #expect(titles.contains("New Blank Version") && titles.contains("Hide Reference"))
        // Choosing v1 in the menu switches to it.
        let item = menu.items[1]
        TestSupport.step(undo) { (item.target as? MenuAction)?.run() }
        #expect(store.document.block(id: id)?.currentVersion.number == 1)
    }

    /// Renders a canvas with references when RENDER=1 (see CLAUDE.md).
    @Test func renderVersions() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo) = try await TestSupport.store([
            "The opening paragraph, settled after a few tries.",
            "The second thought keeps changing; this is the *third* attempt at saying it plainly.",
            "A closing line.",
        ])
        let id = store.document.blocks[1].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }   // block stays in editing → reference shown
        TestSupport.step(undo) {
            store.userEditedText("The second thought, rewritten: shorter and **clearer** than before.", blockID: id)
        }
        let scroll = TestSupport.canvas(for: store, width: 1100, height: 520)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        scroll.layoutSubtreeIfNeeded()
        let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        scroll.cacheDisplay(in: scroll.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("canvas-m2.png"))
    }
}
