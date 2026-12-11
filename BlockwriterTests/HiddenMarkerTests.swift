import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Canvas: rendered-only bold/italic (hidden markers)")
@MainActor
struct HiddenMarkerTests {
    private func editing(_ text: String) async throws -> (DocumentStore, BlockView, NSWindow) {
        let (store, _) = try await TestSupport.store([text], groupsByEvent: true)
        let scroll = TestSupport.canvas(for: store)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        let view = scroll.canvas.blockViews[0]
        window.makeFirstResponder(view.textView)
        return (store, view, window)
    }

    @Test func markersAreInvisible() async throws {
        let (_, view, _) = try await editing("a **bold** c")
        let storage = try #require(view.textView.textStorage)
        let markerFont = try #require(storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
        let boldFont = try #require(storage.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        #expect(markerFont.pointSize < 1)
        #expect(boldFont.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor == .clear)
    }

    @Test func markersStayVisibleWhenTheOptionIsOn() async throws {
        let (store, _) = try await TestSupport.store(["a **bold** c"])
        let scroll = TestSupport.canvas(for: store)
        TestSupport.sync(scroll, store, style: TextStyle(typeface: .sans, size: 15, showsMarkers: true))
        let storage = try #require(scroll.canvas.blockViews[0].textView.textStorage)
        let font = try #require(storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == 15)
    }

    @Test func clickInsideAMarkerLandsOutside() async throws {
        let (_, view, _) = try await editing("a **bold** c")
        view.textView.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(view.textView.selectedRange() == NSRange(location: 2, length: 0))
        view.textView.setSelectedRange(NSRange(location: 9, length: 0))
        #expect(view.textView.selectedRange() == NSRange(location: 10, length: 0))
    }

    @Test func backspaceDeletingTheLastBoldLetterRemovesTheMarkers() async throws {
        let (store, view, _) = try await editing("a **b** c")
        view.textView.setSelectedRange(NSRange(location: 5, length: 0))   // after "b"
        view.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(view.textView.string == "a  c")
        #expect(store.texts == ["a  c"])
    }

    @Test func backspaceAfterHiddenMarkersDeletesTheVisibleCharacter() async throws {
        let (_, view, _) = try await editing("ab**cd**")
        view.textView.setSelectedRange(NSRange(location: 4, length: 0))   // after the opening **
        view.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(view.textView.string == "a**cd**")
    }

    @Test func returnInsideBoldKeepsBothHalvesBold() async throws {
        let (store, view, _) = try await editing("**bold**")
        view.textView.setSelectedRange(NSRange(location: 4, length: 0))
        view.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(view.textView.string == "**bo**\n**ld**")
        #expect(view.textView.selectedRange() == NSRange(location: 9, length: 0))
        #expect(store.texts == ["**bo**\n**ld**"])
    }

    @Test func typingAfterAnOpeningMarkerUsesTheBodyFont() async throws {
        let (_, view, _) = try await editing("**bold**")
        view.textView.setSelectedRange(NSRange(location: 6, length: 0))
        view.textView.insertText("s", replacementRange: view.textView.selectedRange())
        #expect(view.textView.string == "**bolds**")
        let font = try #require(view.textView.textStorage?.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == 15)
    }

    @Test func typingOverADoubleClickedBoldWordKeepsTheCaretThere() async throws {
        let (store, view, _) = try await editing("a **bold** word here")
        let tv = view.textView
        let word = tv.selectionRange(forProposedRange: NSRange(location: 5, length: 0), granularity: .selectByWord)
        tv.setSelectedRange(word)
        tv.insertText("x", replacementRange: tv.selectedRange())
        #expect(tv.string == "a **x** word here" && store.texts == ["a **x** word here"])
        #expect(tv.selectedRange() == NSRange(location: 5, length: 0))
        tv.insertText("y", replacementRange: tv.selectedRange())
        #expect(tv.string == "a **xy** word here")
    }

    @Test func typingOverAPlainSelectionKeepsTheCaretThere() async throws {
        let (_, view, _) = try await editing("one two three")
        let tv = view.textView
        tv.setSelectedRange(NSRange(location: 4, length: 3))
        tv.insertText("x", replacementRange: tv.selectedRange())
        #expect(tv.string == "one x three" && tv.selectedRange() == NSRange(location: 5, length: 0))
    }
}
