import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Opening documents", .serialized)
@MainActor
struct OpeningTests {
    private func canvas(in view: NSView?) -> CanvasDocumentView? {
        guard let view else { return nil }
        return (view as? CanvasDocumentView) ?? view.subviews.lazy.compactMap { canvas(in: $0) }.first
    }

    private func canvas(of document: NSDocument) async throws -> CanvasDocumentView {
        for _ in 0..<40 where canvas(in: document.windowControllers.first?.window?.contentView) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(500))
        return try #require(canvas(in: document.windowControllers.first?.window?.contentView))
    }

    @Test func savedDocumentsStartAtTheTopUnselected() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("open-\(UUID()).blockwriter")
        let (source, _) = try await TestSupport.store((1...60).map { "Block number \($0)" })
        try DocumentPackage.makeFileWrapper(source.document).write(to: file, originalContentsURL: nil)
        defer { try? FileManager.default.removeItem(at: file) }

        let (document, _) = try await NSDocumentController.shared.openDocument(withContentsOf: file, display: true)
        defer { document.close() }
        let canvas = try await canvas(of: document)
        let store = try #require(canvas.store)
        #expect(store.document.blocks.count == 60)
        #expect(store.focusedBlockID == nil && !store.isEditing)
        #expect(canvas.window?.firstResponder === canvas)
        let scroll = try #require(canvas.enclosingScrollView)
        #expect(scroll.contentView.bounds.minY == -scroll.contentInsets.top)
        #expect(!document.isDocumentEdited)

        store.focusAdjacentBlock(1, editing: false)               // ↓
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.focusedBlockID == store.document.blocks[0].id && !store.isEditing)
    }

    /// The canvas can be there before the file's content: no cursor may stay behind in the
    /// placeholder's empty block.
    @Test func contentArrivingLateStillStartsUnselected() async throws {
        let store = DocumentStore(clock: ManualClock())
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        TestSupport.sync(scroll, store)
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.isEditing)                                  // empty: ready to write
        let doc = WritingDocument.imported(text: "one\n\ntwo", clock: ManualClock())
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        store.focusDidChange(to: UUID(), editing: true)           // the placeholder's focus, reported late
        TestSupport.sync(scroll, store)
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.focusedBlockID == nil && !store.isEditing && window.firstResponder === scroll.canvas)
    }

    @Test func newDocumentsAreReadyToWrite() async throws {
        let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
        defer { document.close() }
        let canvas = try await canvas(of: document)
        let store = try #require(canvas.store)
        #expect(store.isEditing && store.focusedBlockID == store.document.blocks[0].id)
        #expect(canvas.window?.firstResponder is BlockTextView)
    }
}
