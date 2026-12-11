import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Canvas")
@MainActor
struct CanvasTests {
    @Test func canvasFollowsStoreOrderAndKeepsViews() async throws {
        let (store, undo) = try await TestSupport.store(["A", "B", "C"])
        let scroll = TestSupport.canvas(for: store)
        let viewB = scroll.canvas.blockViews[1]
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        TestSupport.step(undo) { store.moveFocusedBlock(by: -1) }
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews.map(\.lastText) == ["B", "A", "C"])
        #expect(scroll.canvas.blockViews[0] === viewB)              // same view moved, focus kept
        #expect(viewB.focusState == .editing)
    }

    @Test func splitAndMergeReachTheTextViews() async throws {
        let (store, undo) = try await TestSupport.store(["Hello world", "Next"])
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        store.selection = NSRange(location: 5, length: 0)
        TestSupport.step(undo) { store.splitFocusedBlock() }
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews.map(\.text) == ["Hello", "world", "Next"])
        undo.undo()
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews.map(\.text) == ["Hello world", "Next"])
    }

    @Test func returnOnEmptyTrailingLineSplits() async throws {
        let (store, _) = try await TestSupport.store(["Line"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let block = scroll.canvas.blockViews[0]
        window.makeFirstResponder(block.textView)
        block.textView.setSelectedRange(NSRange(location: 4, length: 0))
        block.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))                              // "Line\n": ordinary newline
        #expect(store.texts == ["Line\n"])
        block.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))                              // on the empty trailing line → new block
        #expect(store.texts == ["Line", ""])
    }

    @Test func escapeLeavesEditing() async throws {
        let (store, _) = try await TestSupport.store(["Line"], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let block = scroll.canvas.blockViews[0]
        window.makeFirstResponder(block.textView)
        #expect(store.isEditing && store.focusedBlockID == block.blockID)
        block.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))   // what Esc sends
        #expect(store.focusRequest?.target.editing == false)
    }

    /// 300 blocks / 80 000 words (SPEC §8 performance target). Reports timings.
    @Test func performanceWith300Blocks() async throws {
        let paragraph = String(repeating: "Příliš žluťoučký kůň úpěl ďábelské ódy and the quick brown fox. ", count: 26)
        let texts = (0..<300).map { "Block \($0). " + paragraph }
        let words = texts.reduce(0) { $0 + $1.split(separator: " ").count }
        #expect(words >= 80_000)
        let (store, _) = try await TestSupport.store(texts, groupsByEvent: true)

        let clock = ContinuousClock()
        var scroll: CanvasScrollView!
        let open = clock.measure { scroll = TestSupport.canvas(for: store) }
        let firstStats = clock.measure { _ = store.statistics }                 // cold cache

        let block = scroll.canvas.blockViews[150]
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        window.makeFirstResponder(block.textView)
        block.textView.setSelectedRange(NSRange(location: 10, length: 0))

        var samples: [Duration] = []
        for _ in 0..<20 {
            samples.append(clock.measure {
                block.textView.insertText("x", replacementRange: block.textView.selectedRange())
                TestSupport.sync(scroll, store)                       // what SwiftUI's update does after each change
                _ = store.statistics                                   // footer + inspector
            })
        }
        let keystroke = samples.sorted()[samples.count / 2]

        // Find open with ~7 800 matches ("fox" in every paragraph): typing stays live.
        store.showFind()
        store.findQuery = "fox"
        let findOpen = clock.measure { TestSupport.sync(scroll, store) }
        window.makeFirstResponder(block.textView)
        var findSamples: [Duration] = []
        for _ in 0..<10 {
            findSamples.append(clock.measure {
                block.textView.insertText("x", replacementRange: block.textView.selectedRange())
                TestSupport.sync(scroll, store)
            })
        }
        let findKeystroke = findSamples.sorted()[findSamples.count / 2]
        print("PERF open 300 blocks: \(open), first statistics: \(firstStats), median keystroke incl. sync + stats: \(keystroke), find open: \(findOpen), keystroke with find: \(findKeystroke)")
        #expect(findKeystroke < .milliseconds(16))
        #expect(open < .seconds(5))
        #expect(keystroke < .milliseconds(16))
    }

    /// Renders a store-backed canvas to a PNG when RENDER=1 (see CLAUDE.md).
    @Test func renderStoreCanvas() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, _) = try await TestSupport.store([
            "The **first** thought, with *italic* and _underscore italic_.",
            "A second block, currently selected after Esc.",
            "Third block being edited.\nWith a second line.",
        ])
        store.focusDidChange(to: store.document.blocks[2].id, editing: true)
        let scroll = TestSupport.canvas(for: store, width: 1100, height: 520)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        scroll.layoutSubtreeIfNeeded()
        let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        scroll.cacheDisplay(in: scroll.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("canvas-m1.png"))
    }
}
