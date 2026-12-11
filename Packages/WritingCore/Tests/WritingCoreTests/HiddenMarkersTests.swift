import Foundation
import Testing
@testable import WritingCore

@Suite("Hidden markers: cursor and edits")
struct HiddenMarkersTests {
    // "a **bold** c": a=0 ' '=1 **=2,3 b=4 o=5 l=6 d=7 **=8,9 ' '=10 c=11
    let h = HiddenMarkers(text: "a **bold** c")

    @Test func hiddenCharacters() {
        #expect(h.isHidden(2) && h.isHidden(3) && !h.isHidden(4) && h.isHidden(9) && !h.isHidden(10))
        #expect(h.looksTheSame(2, 4) && !h.looksTheSame(2, 5))
    }

    @Test func arrowRightPassesHiddenMarkersInOneStep() {
        #expect(h.snapCaret(from: 2, to: 3, keyboard: true) == 5)    // after "b"
        #expect(h.snapCaret(from: 7, to: 8, keyboard: true) == 8)    // after "d", inside bold
        #expect(h.snapCaret(from: 8, to: 9, keyboard: true) == 11)   // past closing ** and the space
    }

    @Test func arrowLeftPassesHiddenMarkersInOneStep() {
        #expect(h.snapCaret(from: 5, to: 4, keyboard: true) == 4)
        #expect(h.snapCaret(from: 4, to: 3, keyboard: true) == 1)    // before the space
        #expect(h.snapCaret(from: 11, to: 10, keyboard: true) == 10)
        #expect(h.snapCaret(from: 10, to: 9, keyboard: true) == 7)   // before "d"
    }

    @Test func clicksInsideMarkersLandOutsideTheSpan() {
        #expect(h.snapCaret(from: 0, to: 3, keyboard: false) == 2)
        #expect(h.snapCaret(from: 0, to: 9, keyboard: false) == 10)
        #expect(h.snapCaret(from: 0, to: 6, keyboard: false) == 6)
    }

    @Test func selectionsExpandOutOfMarkers() {
        #expect(h.snapSelection(NSRange(location: 3, length: 3)) == NSRange(location: 2, length: 4))
        #expect(h.snapSelection(NSRange(location: 5, length: 4)) == NSRange(location: 5, length: 5))
    }

    @Test func deletingAllContentRemovesTheMarkers() {
        let edit = h.balancedEdit(replacing: NSRange(location: 4, length: 4), with: "")
        #expect(edit == HiddenMarkers.Edit(range: NSRange(location: 2, length: 8), replacement: "", caret: 2))
        let single = HiddenMarkers(text: "**b**").balancedEdit(replacing: NSRange(location: 2, length: 1), with: "")
        #expect(single?.range == NSRange(location: 0, length: 5))
    }

    @Test func partialDeletionKeepsMarkers() {
        // Delete "a bo" (0..<6 covers the opening **): "ld" stays bold.
        let edit = h.balancedEdit(replacing: NSRange(location: 0, length: 6), with: "")
        #expect(edit == HiddenMarkers.Edit(range: NSRange(location: 0, length: 6), replacement: "**", caret: 0))
        let typed = h.balancedEdit(replacing: NSRange(location: 0, length: 6), with: "X")
        #expect(typed?.replacement == "X**")
        // Typing over the bold word keeps it bold (no change needed).
        #expect(h.balancedEdit(replacing: NSRange(location: 4, length: 4), with: "word") == nil)
        // Plain edits need no change.
        #expect(h.balancedEdit(replacing: NSRange(location: 0, length: 1), with: "") == nil)
    }

    @Test func deletionCoveringTheClosingMarkerKeepsBalance() {
        // Select "ld** c" (6..<12): "bo" stays bold.
        let edit = h.balancedEdit(replacing: NSRange(location: 6, length: 6), with: "")
        let ns = h.text as NSString
        let result = ns.replacingCharacters(in: edit!.range, with: edit!.replacement)
        #expect(result == "a **bo**")
        #expect(edit!.caret == 6)
    }
}

@Suite("Hidden markers: line breaks")
struct HiddenMarkersLineBreakTests {
    @Test func newlineInsideBoldClosesAndReopens() {
        let h = HiddenMarkers(text: "**bold**")
        let edit = h.balancedEdit(replacing: NSRange(location: 4, length: 0), with: "\n")
        #expect(edit == HiddenMarkers.Edit(range: NSRange(location: 4, length: 0), replacement: "**\n**", caret: 9))
        let result = ("**bold**" as NSString).replacingCharacters(in: edit!.range, with: edit!.replacement)
        #expect(result == "**bo**\n**ld**")
        #expect(MarkdownScanner.spans(in: result).count == 2)
        // At the edges of the content nothing special is needed.
        #expect(h.balancedEdit(replacing: NSRange(location: 2, length: 0), with: "\n") == nil)
    }
}

@Suite("Emphasis toggle on a word")
struct EmphasisWordTests {
    @Test func caretInsideWordTogglesTheWord() {
        let r = Emphasis.bold.toggle(in: "a word here", selection: NSRange(location: 4, length: 0))
        #expect(r.text == "a **word** here" && r.selection == NSRange(location: 6, length: 0))
        let back = Emphasis.bold.toggle(in: r.text, selection: r.selection)
        #expect(back.text == "a word here" && back.selection == NSRange(location: 4, length: 0))
    }
}
