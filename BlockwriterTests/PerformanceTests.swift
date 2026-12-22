import AppKit
import SwiftUI
import Testing
import WritingCore
@testable import Blockwriter

/// Speed of the whole window, not just the canvas (Debug build, so limits are generous).
@Suite("Performance", .serialized)
@MainActor
struct PerformanceTests {
    static let sentence = "Příliš žluťoučký kůň úpěl ďábelské ódy and the *quick* brown fox. "
    let clock = ContinuousClock()

    @Test func outlineTitlesAreReused() async throws {
        let text = String(repeating: Self.sentence, count: 24)
        let (store, undo) = try await TestSupport.store((0..<300).map { "\($0) " + text })
        let first = clock.measure { for block in store.document.blocks { _ = store.outlineTitle(block) } }
        let again = clock.measure { for block in store.document.blocks { _ = store.outlineTitle(block) } }
        print("PERF outline titles of 300 blocks: first \(first), again \(again)")
        #expect(again < .milliseconds(5))
        let block = store.document.blocks[7]
        #expect(store.outlineTitle(block) == block.outlineTitle)
        TestSupport.step(undo) { store.userEditedText("*New* title\nmore", blockID: block.id) }
        #expect(store.outlineTitle(store.document.blocks[7]) == "New title")
    }

    @Test func typingInAFullWindow() async throws {
        let text = String(repeating: Self.sentence, count: 24)
        let (store, _) = try await TestSupport.store((0..<300).map { "\($0) " + text }, groupsByEvent: true)
        let host = NSHostingViewFactory.make(store)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        func canvas(in view: NSView) -> CanvasDocumentView? {
            (view as? CanvasDocumentView) ?? view.subviews.lazy.compactMap(canvas(in:)).first
        }
        let block = try #require(canvas(in: host)).blockViews[150]
        store.requestFocus(FocusTarget(blockID: block.blockID, selection: NSRange(location: 5, length: 0)))
        try await Task.sleep(for: .milliseconds(500))
        var samples: [Duration] = []
        for _ in 0..<15 {
            samples.append(clock.measure {
                block.textView.insertText("x", replacementRange: block.textView.selectedRange())
                host.layoutSubtreeIfNeeded()
                CATransaction.flush()
            })
            try await Task.sleep(for: .milliseconds(20))
        }
        let median = samples.sorted()[samples.count / 2]
        print("PERF keystroke in a full window, 300 blocks: \(median)")
        #expect(block.presentation.text == store.document.blocks[150].currentVersion.text)
        #expect(median < .milliseconds(60))
    }

    @Test func fontChangeInAHugeBlock() async throws {
        let text = String(repeating: Self.sentence, count: 1_800)        // 20 000 words, one paragraph
        let (store, _) = try await TestSupport.store([text])
        let scroll = TestSupport.canvas(for: store)
        let change = clock.measure { TestSupport.sync(scroll, store, style: TextStyle(typeface: .sans, size: 17)) }
        print("PERF font size change in a 20 000-word block: \(change)")
        #expect(change < .seconds(1))
        let storage = try #require(scroll.canvas.blockViews[0].textView.textStorage)
        let word = (text as NSString).range(of: "quick")
        let font = try #require(storage.attribute(.font, at: word.location, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == 17 && font.fontDescriptor.symbolicTraits.contains(.italic))
    }
}
