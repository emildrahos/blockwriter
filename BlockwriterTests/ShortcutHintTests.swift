import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Shortcut hints")
@MainActor
struct ShortcutHintTests {
    func hints(_ store: DocumentStore) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ShortcutHints.current(store).map { ($0.keys, $0.label) })   // no key twice
    }

    /// One: a (2 versions), b · Two: c
    func chapters() async throws -> (DocumentStore, UndoManager) {
        let (store, undo) = try await TestSupport.store(["x"])
        let doc = WritingDocument.imported(text: "## One\n\na\n\nb\n\n## Two\n\nc", clock: ManualClock())
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        TestSupport.step(undo) { store.newVersion(.duplicate, blockID: store.document.blocks[1].id) }
        return (store, undo)
    }

    @Test func hintsFollowTheFocus() async throws {
        let (store, _) = try await chapters()
        let ids = store.document.blocks.map(\.id)
        #expect(hints(store)["↑ ↓"] == "Select a block" && hints(store)["esc"] == nil)

        store.focusDidChange(to: ids[1], editing: false)                  // text block, selected
        #expect(hints(store)["↩"] == "Edit" && hints(store)["⌘← →"] == "Versions" && hints(store)["⌘↑ ↓"] == "Move" && hints(store)["⌫"] == "Trash")
        #expect(ShortcutHints.current(store).last == ShortcutHint("esc", "Deselect"))
        store.focusDidChange(to: ids[2], editing: false)                  // only one version
        #expect(hints(store)["⌘← →"] == nil)

        store.focusDidChange(to: ids[1], editing: true)
        #expect(hints(store)["⌘↩"] != nil && hints(store)["⌥⌘[ ]"] == "Versions" && hints(store)["⌫"] == nil)
        #expect(ShortcutHints.current(store).last == ShortcutHint("esc", "Stop editing"))

        store.focusDidChange(to: ids[0], editing: true)                   // chapter title
        #expect(hints(store)["↩"] == "Go to the text" && hints(store)["⌘B ⌘I"] == nil && hints(store)["⌥⌘N"] == "New version")
        store.focusDidChange(to: ids[0], editing: false)
        #expect(hints(store)["↩"] == "Edit title" && hints(store)["⌥⌘F"] == "Only this chapter")
        #expect(hints(store)["⌘D"] == nil && hints(store)["⇧⌘P"] == nil)
    }

    @Test func hintsFollowTheModes() async throws {
        let (store, undo) = try await chapters()
        let ids = store.document.blocks.map(\.id)
        store.focusDidChange(to: ids[0], editing: false)
        store.toggleShownChapter()
        #expect(hints(store)["⌥⌘F"] == "Whole document" && hints(store)["⌘↑ ↓"] == nil)
        TestSupport.step(undo) { store.toggleFocusMode() }
        #expect(ShortcutHints.current(store).first == ShortcutHint("⇧⌘F", "Leave focus mode"))
        store.showFind()
        #expect(hints(store).keys.sorted() == ["⇧⌘G", "⌘G"].sorted())
        store.closeFind()
        store.toggleReadMode()
        #expect(hints(store)["esc"] == "Leave read mode")
        store.toggleReadMode()

        TestSupport.step(undo) { store.toggleFocusMode() }
        store.toggleShownChapter()
        TestSupport.step(undo) { store.moveBlock(ids[2], to: .parked, at: 0) }
        store.focusDidChange(to: ids[2], editing: false)
        #expect(hints(store)["⇧⌘P"] == "Unpark")
    }

    @Test func readOnlyDocumentsOnlySuggestLooking() async throws {
        let (store, _) = try await TestSupport.store(["a"])
        try await store.apply(snapshot: DecodedDocument(document: store.document, newerSchemaVersion: 99), previous: nil)
        #expect(hints(store).keys.sorted() == ["↑ ↓", "⇧⌘E", "⌘F"].sorted())
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        #expect(hints(store).keys.sorted() == ["↑ ↓", "esc"].sorted())
    }

    /// ⇧⌘K belongs to the panel alone.
    @Test func panelShortcutIsUnique() throws {
        func items(_ menu: NSMenu) -> [NSMenuItem] {
            menu.update()
            return menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
        }
        let found = items(try #require(NSApp.mainMenu)).filter {
            let flags = $0.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
            return ($0.keyEquivalent == "k" && flags == [.command, .shift]) || ($0.keyEquivalent == "K" && flags.contains(.command))
        }
        #expect(found.map(\.title) == ["Show Available Shortcuts"])
    }

    /// Renders the window with the panel when RENDER=1: selected, editing in a narrow window, focus mode, off.
    @Test func renderHints() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo) = try await chapters()
        store.focusDidChange(to: store.document.blocks[1].id, editing: false)
        let shown = Preferences.shared.showsShortcutHints
        defer { Preferences.shared.showsShortcutHints = shown }
        for (name, width) in [("hints", 1300.0), ("hints-narrow", 720), ("hints-focus", 1300), ("hints-off", 1300)] {
            Preferences.shared.showsShortcutHints = name != "hints-off"
            if name == "hints-focus" { TestSupport.step(undo) { store.toggleFocusMode() } }
            let host = NSHostingViewFactory.make(store)
            host.frame.size = NSSize(width: width, height: 480)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            store.requestFocus(FocusTarget(blockID: store.document.blocks[1].id, selection: nil, editing: name != "hints"))
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
        }
    }
}
