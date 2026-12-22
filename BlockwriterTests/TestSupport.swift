import AppKit
import WritingCore
@testable import Blockwriter

@MainActor
enum TestSupport {
    /// A store with the given block texts and its own undo manager (one group per call to `step`).
    /// With `groupsByEvent: true` the undo manager behaves like the app's (needed when typing through text views).
    static func store(_ texts: [String], clock: ManualClock = ManualClock(),
                      groupsByEvent: Bool = false) async throws -> (DocumentStore, UndoManager) {
        let store = DocumentStore(clock: clock)
        var doc = WritingDocument(createdAt: clock.now())
        doc.blocks = texts.map { Block.withText($0, at: clock.now(), origin: nil) }
        try await store.apply(snapshot: DecodedDocument(document: doc), previous: nil)
        let undo = UndoManager()
        undo.groupsByEvent = groupsByEvent
        store.undoManager = undo
        return (store, undo)
    }

    /// Runs `body` as one undo group, like one user event.
    static func step(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    static func canvas(for store: DocumentStore, width: CGFloat = 1000, height: CGFloat = 700) -> CanvasScrollView {
        let scroll = CanvasScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.canvas.store = store
        sync(scroll, store)
        scroll.tile()
        return scroll
    }

    static func sync(_ scroll: CanvasScrollView, _ store: DocumentStore, style: TextStyle = TextStyle(typeface: .sans, size: 15),
                     typewriter: Bool = false) {
        scroll.canvas.sync(state(store, style: style, typewriter: typewriter))
    }

    /// The canvas state the app would build (fixed style, default editor settings).
    static func state(_ store: DocumentStore, style: TextStyle = TextStyle(typeface: .sans, size: 15),
                      typewriter: Bool = false) -> CanvasState {
        CanvasState(blocks: store.canvasBlocks, focusedBlockID: store.focusedBlockID,
                    isEditing: store.isEditing, focusRequest: store.focusRequest,
                    style: style, editable: !store.isReadOnly,
                    hideAllReferences: store.document.settings.hideAllReferences,
                    parked: store.canvasParked, showsParked: store.showsParkedShelf,
                    focusMode: store.isFocusMode, typewriter: typewriter,
                    findMatches: store.findMatches, findCurrent: store.findCurrent,
                    findReveal: store.findReveal, review: store.reviewComparison,
                    reviewReveal: store.reviewReveal, moveReveal: store.moveReveal,
                    shownChapterID: store.shownChapterRange == nil ? nil : store.shownChapterID,
                    firstIndex: store.shownChapterRange?.lowerBound ?? 0)
    }

}

extension DocumentStore {
    var texts: [String] { document.blocks.map(\.currentVersion.text) }
}
