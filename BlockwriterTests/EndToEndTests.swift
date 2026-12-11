import AppKit
import Testing
import UniformTypeIdentifiers
import WritingCore
@testable import Blockwriter

/// SPEC §10 "Definition of done for v1", end to end through the store (the same actions
/// the menus and shortcuts call), the canvas, read mode, export and a real save/reopen.
@Suite("End to end: definition of done for v1")
@MainActor
struct EndToEndTests {
    let clock = ManualClock()

    /// What the canvas does with a focus request once SwiftUI has updated.
    private func followFocus(_ store: DocumentStore) {
        guard let target = store.focusRequest?.target else { return }
        store.focusDidChange(to: target.blockID, editing: target.editing)
        if let selection = target.selection { store.selection = selection }
    }

    /// Types into the focused block (one coalesced edit) and moves the cursor to the end.
    private func type(_ text: String, _ store: DocumentStore, _ undo: UndoManager) {
        let id = store.focusedBlockID!
        let current = store.document.block(id: id)!.currentVersion.text
        clock.advance(by: 45)
        TestSupport.step(undo) { store.userEditedText(current + text, blockID: id) }
        store.selection = NSRange(location: ((current + text) as NSString).length, length: 0)
    }

    private func focus(_ id: UUID, _ store: DocumentStore) {
        store.focusDidChange(to: id, editing: true)
        store.selection = NSRange(location: (store.document.block(id: id)!.currentVersion.text as NSString).length, length: 0)
    }

    @Test func writeReviseParkReadExportQuitAndReopen() async throws {
        clock.set(Date(timeIntervalSince1970: 1_800_000_000))
        let store = DocumentStore(clock: clock)
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        let scroll = TestSupport.canvas(for: store)

        // 1. Write a dozen blocks: type, then ⌘Return for the next one.
        let paragraphs = [
            "The harbour was grey that morning.",
            "She counted the **boats** twice.",
            "Nobody came to the pier.",
            "Příliš žluťoučký kůň úpěl ďábelské ódy.",
            "The *harbour master* kept his window dark.",
            "A gull landed on the rail and left again.",
            "By noon the fog had lifted.",
            "She walked back along the water.",
            "The café was open, the radio on.",
            "Someone had left a newspaper behind.",
            "She did not read it.",
            "Evening came early.",
        ]
        focus(store.document.blocks[0].id, store)
        for (i, text) in paragraphs.enumerated() {
            type(text, store, undo)
            if i < paragraphs.count - 1 {
                TestSupport.step(undo) { store.splitFocusedBlock() }   // at the end: a new empty block
                followFocus(store)
            }
        }
        #expect(store.texts == paragraphs)

        // 2. Rewrite several blocks over multiple versions, seeing the previous one below.
        let ids = store.document.blocks.map(\.id)
        for (index, rewrite) in [(0, "The harbour was grey and still that morning."),
                                 (6, "By noon the fog had lifted from the bay.")] {
            focus(ids[index], store)
            TestSupport.step(undo) { store.newVersion(.duplicate) }
            let id = ids[index]
            clock.advance(by: 30)
            TestSupport.step(undo) { store.userEditedText(rewrite, blockID: id) }
        }
        focus(ids[2], store)
        TestSupport.step(undo) { store.newVersion(.blank) }
        type("Nobody came.", store, undo)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        type(" Not even the ferry.", store, undo)
        #expect(store.document.block(id: ids[2])?.versions.count == 3)
        TestSupport.sync(scroll, store)
        let editedView = try #require(scroll.canvas.blockViews.first { $0.blockID == ids[2] })
        #expect(editedView.presentation.reference?.text == "Nobody came.")      // previous version below

        // 3. Split and merge thoughts.
        focus(ids[5], store)
        store.selection = NSRange(location: ("A gull landed on the rail" as NSString).length, length: 0)
        TestSupport.step(undo) { store.splitFocusedBlock() }
        followFocus(store)
        let splitTail = store.focusedBlockID!
        #expect(store.document.block(id: splitTail)?.currentVersion.text == "and left again.")
        focus(ids[9], store)
        TestSupport.step(undo) { store.mergeFocusedWithNext() }                 // + "She did not read it."
        followFocus(store)
        #expect(store.document.block(id: ids[9])?.currentVersion.text
                == "Someone had left a newspaper behind.\n\nShe did not read it.")

        // 4. Reorder (keyboard and drag-equivalent).
        focus(ids[11], store)
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        TestSupport.step(undo) { store.moveBlock(ids[3], toOffset: 0) }
        #expect(store.document.blocks.first?.id == ids[3])

        // 5. Park a few.
        for id in [ids[4], ids[7]] {
            focus(id, store)
            TestSupport.step(undo) { store.toggleParkFocusedBlock() }
        }
        #expect(store.document.parked.map(\.id) == [ids[4], ids[7]])
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.parkedViews.map(\.blockID) == [ids[4], ids[7]])

        // 6. Read the final copy in read mode: active blocks only, markers removed.
        let finalTexts = store.document.blocks.map(\.currentVersion.text)
        store.toggleReadMode()
        #expect(store.isReadMode)
        let rendered = ReadModeScrollView.render(store.document.finalCopyBlocks, style: TextStyle(typeface: .sans, size: 15)).string
        #expect(!rendered.contains("**") && rendered.contains("She counted the boats twice."))
        #expect(!rendered.contains("The harbour master kept"))                  // parked
        #expect(rendered.components(separatedBy: "\n\n").count >= finalTexts.count)
        store.exitReadMode()

        // 7. Export to Markdown.
        let markdown = store.document.exportText(.markdown)
        #expect(markdown == finalTexts.joined(separator: "\n\n") + "\n")
        #expect(markdown.contains("**boats**"))

        // 8. Quit (save to a real package on disk) and reopen.
        let before = try await store.snapshot(contentType: .blockwriterDocument)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Harbour").appendingPathExtension(DocumentPackage.fileExtension)
        try DocumentPackage.makeFileWrapper(before.document).write(to: url, options: .atomic, originalContentsURL: nil)

        let reopened = DocumentStore(clock: clock)
        let decoded = try DocumentPackage.read(try FileWrapper(url: url))
        try await reopened.apply(snapshot: decoded, previous: nil)

        // Every block, version and timestamp intact.
        #expect(reopened.document == before.document)
        #expect(reopened.document.blocks.map(\.currentVersion.text) == finalTexts)
        #expect(reopened.document.parked.map(\.id) == [ids[4], ids[7]])
        let block2 = try #require(reopened.document.block(id: ids[2]))
        let original2 = try #require(store.document.block(id: ids[2]))
        #expect(block2.versions.map(\.number) == [1, 2, 3])
        #expect(block2.versions.map(\.createdAt) == original2.versions.map(\.createdAt))
        #expect(block2.versions.map(\.lastEditedAt) == original2.versions.map(\.lastEditedAt))
        #expect(block2.versions.allSatisfy { $0.lastEditedAt != nil })
        #expect(reopened.document.lastEditedAt == store.document.lastEditedAt)
        #expect(reopened.document.activeWritingSeconds == store.document.activeWritingSeconds && reopened.document.activeWritingSeconds > 0)
        #expect(!reopened.document.dailyLog.isEmpty)

        // The reopened document shows the same canvas and statistics.
        let reopenedCanvas = TestSupport.canvas(for: reopened)
        #expect(reopenedCanvas.canvas.activeViews.map(\.lastText) == finalTexts)
        #expect(reopened.statistics.finalCopy == store.statistics.finalCopy)

        // And it can still be edited and undone after reopening.
        let undo2 = UndoManager()
        undo2.groupsByEvent = false
        reopened.undoManager = undo2
        reopened.focusDidChange(to: ids[3], editing: true)
        TestSupport.step(undo2) { reopened.userEditedText("Changed.", blockID: ids[3]) }
        #expect(reopened.document.block(id: ids[3])?.currentVersion.text == "Changed.")
        undo2.undo()
        // Undo restores the text; edit timestamps and writing time keep the history.
        #expect(reopened.document.blocks.map(\.currentVersion.text) == finalTexts)
    }
}
