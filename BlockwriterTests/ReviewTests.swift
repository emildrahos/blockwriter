import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Reviewing AI versions", .serialized)
@MainActor
struct ReviewTests {
    let original = ["Prilis zlutoucky kun", "vlastni text", "upel dabelske ody", "Rekl, ze prijde."]
    let corrected = ["Příliš žluťoučký kůň", nil, "úpěl ďábelské ódy", "Řekl, že přijde."]

    /// Three of four blocks with an AI version.
    func store(groupsByEvent: Bool = false) async throws -> (DocumentStore, UndoManager, [UUID]) {
        let (store, undo) = try await TestSupport.store(original)
        let requests = zip(store.document.blocks, corrected).compactMap { block, text in
            text.map { AIVersionRequest(block: store.document.shortID(block.id), rev: block.currentVersion.revision, text: $0) }
        }
        TestSupport.step(undo) { _ = store.addAIVersions(requests, onlyDiacritics: true) }
        return (store, undo, store.document.blocks.map(\.id))
    }

    /// Focus requests are applied by the canvas; here by hand.
    func applyFocus(_ store: DocumentStore) {
        if let target = store.focusRequest?.target { store.focusDidChange(to: target.blockID, editing: target.editing) }
    }

    @Test func goingThroughThem() async throws {
        let (store, undo, ids) = try await store()
        #expect(store.isReviewBarVisible && store.reviewPosition == nil && store.focusedBlockID == nil)   // doesn't take over
        #expect(ReviewBar.status(count: 3, position: nil) == "3 AI versions to check")
        store.stepReview(by: 1); applyFocus(store)
        #expect(store.focusedBlockID == ids[0] && !store.isEditing && store.reviewPosition == 1)
        store.stepReview(by: -1); applyFocus(store)
        #expect(store.focusedBlockID == ids[3])                                          // wraps
        store.stepReview(by: 1); applyFocus(store)

        TestSupport.step(undo) { store.keepAIVersion() }; applyFocus(store)
        #expect(store.focusedBlockID == ids[2] && store.reviewPosition == 1 && store.blocksToReview.count == 2)
        TestSupport.step(undo) { store.rejectAIVersion() }; applyFocus(store)
        #expect(store.focusedBlockID == ids[3] && store.texts[2] == original[2] && store.document.blocks[2].versions.count == 1)
        TestSupport.step(undo) { store.keepAIVersion() }; applyFocus(store)
        #expect(!store.isReviewBarVisible && store.blocksToReview.isEmpty && store.focusedBlockID == ids[3])

        // Each decision is one step; the bar comes back with it.
        undo.undo(); applyFocus(store)
        #expect(store.isReviewBarVisible && store.focusedBlockID == ids[3] && store.reviewPosition == 1)
        undo.undo(); applyFocus(store)
        #expect(store.texts[2] == corrected[2] && store.focusedBlockID == ids[2])
        TestSupport.step(undo) { store.keepAllAIVersions() }
        #expect(!store.isReviewBarVisible)
        undo.undo()
        #expect(store.blocksToReview.count == 2)
    }

    @Test func closingAndComingBack() async throws {
        let (store, undo, ids) = try await store()
        store.closeReview()
        #expect(!store.isReviewBarVisible && store.blocksToReview.count == 3)
        // A single block can be decided without the bar; nothing jumps.
        store.focusDidChange(to: ids[0], editing: false)
        let request = store.focusRequest
        TestSupport.step(undo) { store.keepAIVersion() }
        #expect(store.focusRequest == request && !store.isReviewing && store.blocksToReview.count == 2)
        store.focusDidChange(to: ids[1], editing: false)
        store.stepReview(by: 1); applyFocus(store)
        #expect(store.isReviewBarVisible && store.focusedBlockID == ids[2])               // from here on
        // Find takes the bar's place and gives it back.
        store.showFind()
        #expect(!store.isReviewBarVisible && store.reviewComparison == nil)
        store.closeFind()
        #expect(store.isReviewBarVisible)
        // The user's own block has nothing to decide.
        store.focusDidChange(to: ids[1], editing: false)
        let before = store.document
        store.keepAIVersion(); store.rejectAIVersion()
        #expect(store.document == before)
    }

    @Test func theCanvasComparesWithTheOriginal() async throws {
        let (store, undo, ids) = try await store()
        let scroll = TestSupport.canvas(for: store)
        let views = scroll.canvas.blockViews
        #expect(views.map(\.versionControl.title) == ["AI v2 / 2", "v1", "AI v2 / 2", "AI v2 / 2"])
        store.focusDidChange(to: ids[3], editing: false)
        TestSupport.sync(scroll, store)
        #expect(store.isReviewBarVisible && views[3].presentation.reference == nil)       // only offered so far
        store.stepReview(by: 1); store.stepReview(by: -1)
        store.focusDidChange(to: ids[3], editing: false)
        TestSupport.sync(scroll, store)
        #expect(views[3].presentation.reference?.text == original[3])                     // selected is enough here
        let comparison = try #require(store.reviewComparison)
        #expect(comparison.diff.new.map { (corrected[3]! as NSString).substring(with: $0) } == ["Řekl", "že přijde"])
        #expect(highlighted(views[3].textView) == ["Řekl", "že přijde"])
        #expect(highlighted(views[3].referenceTextView) == ["Rekl", "ze prijde"])
        #expect(highlighted(views[0].textView).isEmpty)

        // Editing keeps the comparison current; the version stays to be checked.
        store.focusDidChange(to: ids[3], editing: true)
        TestSupport.step(undo) { store.userEditedText("Řekl, že prijde.", blockID: ids[3]) }
        TestSupport.sync(scroll, store)
        #expect(highlighted(views[3].textView) == ["Řekl", "že"] && store.reviewPosition == 3)

        TestSupport.step(undo) { store.keepAIVersion() }
        store.focusDidChange(to: ids[3], editing: false)
        TestSupport.sync(scroll, store)
        #expect(views[3].versionControl.title == "v2 / 2" && views[3].presentation.reference == nil)
        #expect(highlighted(views[3].textView).isEmpty)
    }

    private func highlighted(_ view: BlockTextView) -> [String] {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager else { return [] }
        var found: [String] = []
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) { _, attributes, range in
            if attributes[.backgroundColor] != nil {
                let start = content.offset(from: content.documentRange.location, to: range.location)
                let length = content.offset(from: range.location, to: range.endLocation)
                if length > 0 { found.append((view.string as NSString).substring(with: NSRange(location: start, length: length))) }
            }
            return true
        }
        return found
    }

    /// A block far down comes into view as a whole, clear of the bar.
    @Test func theBlockComesIntoView() async throws {
        let long = (1...60).map { "Odstavec cislo \($0) " + String(repeating: "slovo ", count: 40) }
        let (store, undo) = try await TestSupport.store(long)
        let block = store.document.blocks[50]
        TestSupport.step(undo) {
            _ = store.addAIVersions([AIVersionRequest(block: store.document.shortID(block.id), rev: block.currentVersion.revision,
                                                      text: long[50].replacingOccurrences(of: "cislo", with: "číslo"))], onlyDiacritics: false)
        }
        let host = NSHostingViewFactory.make(store)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(400))
        store.stepReview(by: 1)
        try await Task.sleep(for: .milliseconds(500))
        func canvas(in view: NSView) -> CanvasDocumentView? {
            (view as? CanvasDocumentView) ?? view.subviews.lazy.compactMap { canvas(in: $0) }.first
        }
        let canvas = try #require(canvas(in: host)), clip = try #require(canvas.enclosingScrollView).contentView
        let view = canvas.blockViews[50]
        #expect(store.reviewPosition == 1 && view.presentation.reference != nil)
        #expect(view.frame.minY >= clip.bounds.minY + 60 && view.frame.maxY <= clip.bounds.maxY, "\(view.frame) in \(clip.bounds)")
    }

    /// Renders the review when RENDER=1.
    @Test func renderReview() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, _, _) = try await store()
        let host = NSHostingViewFactory.make(store)
        host.frame.size = NSSize(width: 1140, height: 560)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(400))
        store.stepReview(by: -1)
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("review.png"))
    }
}
