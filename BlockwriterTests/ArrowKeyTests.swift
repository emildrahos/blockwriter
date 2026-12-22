import AppKit
import SwiftUI
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Arrow keys in a real window")
@MainActor
struct ArrowKeyTests {
    func canvas(in view: NSView) -> CanvasDocumentView? {
        if let found = view as? CanvasDocumentView { return found }
        for sub in view.subviews { if let found = canvas(in: sub) { return found } }
        return nil
    }

    /// Key events sent through the application, like real key presses.
    @Test func commandArrowsSwitchVersionsAndMoveTheSelectedBlock() async throws {
        let (store, undo) = try await TestSupport.store(["First", "Second", "Third"])
        let id = store.document.blocks[1].id
        TestSupport.step(undo) { store.newVersion(.duplicate, blockID: id) }
        TestSupport.step(undo) { store.userEditedText("Second, rewritten", blockID: id) }
        undo.groupsByEvent = true
        let host = NSHostingViewFactory.make(store)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }
        try await settle()
        let canvas = try #require(canvas(in: host))
        store.requestFocus(FocusTarget(blockID: id, selection: nil, editing: false))
        try await settle()
        #expect(store.focusedBlockID == id && !store.isEditing && window.firstResponder === canvas)

        func press(_ keyCode: UInt16, _ character: Int, command: Bool = false) async throws {
            let text = String(UnicodeScalar(UInt32(character))!)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? [.function, .numericPad, .command] : [.function, .numericPad],
                                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: text, charactersIgnoringModifiers: text,
                                                      isARepeat: false, keyCode: keyCode))
            // The order AppKit uses (the test app may not be active, so not through NSApp).
            let taken = window.performKeyEquivalent(with: event)
            let menu = !taken && NSApp.mainMenu?.performKeyEquivalent(with: event) == true
            if !taken && !menu { window.sendEvent(event) }
            try await settle()
        }
        func shown() -> String? { canvas.blockViews.first { $0.blockID == id }?.text }
        try await press(123, NSLeftArrowFunctionKey, command: true)
        #expect(store.document.block(id: id)?.currentVersion.number == 1 && shown() == "Second")
        #expect(store.focusedBlockID == id && !store.isEditing && window.firstResponder === canvas)
        try await press(124, NSRightArrowFunctionKey, command: true)
        #expect(store.document.block(id: id)?.currentVersion.number == 2 && shown() == "Second, rewritten")
        try await press(126, NSUpArrowFunctionKey)
        #expect(store.focusedBlockID == store.document.blocks[0].id)
        try await press(125, NSDownArrowFunctionKey)
        #expect(store.focusedBlockID == id && !store.isEditing)
        try await press(123, NSLeftArrowFunctionKey, command: true)
        #expect(store.document.block(id: id)?.currentVersion.number == 1 && shown() == "Second")

        // Without ⌘, ← → leave the versions alone.
        try await press(124, NSRightArrowFunctionKey)
        #expect(store.document.block(id: id)?.currentVersion.number == 1)

        // ⌘↑ / ⌘↓ move the block, which stays selected.
        func place() -> Int? { store.document.blocks.firstIndex { $0.id == id } }
        try await press(126, NSUpArrowFunctionKey, command: true)
        #expect(place() == 0 && store.focusedBlockID == id && !store.isEditing)
        try await press(125, NSDownArrowFunctionKey, command: true)
        try await press(125, NSDownArrowFunctionKey, command: true)
        #expect(place() == 2 && store.focusedBlockID == id && window.firstResponder === canvas)

        // While editing they stay the text's own shortcuts.
        store.requestFocus(FocusTarget(blockID: id, selection: NSRange(location: 3, length: 0), editing: true))
        try await settle()
        try await press(126, NSUpArrowFunctionKey, command: true)
        #expect(place() == 2 && store.isEditing && store.selection.location == 0)
    }
}
