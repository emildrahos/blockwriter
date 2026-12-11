import Foundation
import Testing
@testable import WritingCore

@Suite("Emphasis toggle (⌘B / ⌘I)")
struct EmphasisTests {
    func t(_ e: Emphasis, _ text: String, _ loc: Int, _ len: Int) -> (String, NSRange) {
        let r = e.toggle(in: text, selection: NSRange(location: loc, length: len))
        return (r.text, r.selection)
    }

    @Test func wrapsSelection() {
        let r = t(.bold, "a word here", 2, 4)
        #expect(r.0 == "a **word** here" && r.1 == NSRange(location: 4, length: 4))
        let i = t(.italic, "a word here", 2, 4)
        #expect(i.0 == "a *word* here" && i.1 == NSRange(location: 3, length: 4))
    }

    @Test func unwrapsWhenMarkersAreOutsideOrInside() {
        #expect(t(.bold, "a **word** here", 4, 4) == ("a word here", NSRange(location: 2, length: 4)))
        #expect(t(.bold, "a **word** here", 2, 8) == ("a word here", NSRange(location: 2, length: 4)))
        #expect(t(.italic, "a *word* here", 3, 4) == ("a word here", NSRange(location: 2, length: 4)))
        #expect(t(.italic, "a _word_ here", 3, 4) == ("a word here", NSRange(location: 2, length: 4)))
    }

    @Test func boldAndItalicCombine() {
        // Italic inside bold adds a star; bold around italic adds two.
        #expect(t(.italic, "**word**", 2, 4).0 == "***word***")
        #expect(t(.bold, "*word*", 1, 4).0 == "***word***")
        #expect(t(.italic, "***word***", 3, 4).0 == "**word**")
        #expect(t(.bold, "***word***", 3, 4).0 == "*word*")
    }

    @Test func whitespaceStaysOutside() {
        #expect(t(.bold, "a word here", 1, 6).0 == "a **word** here")
    }

    @Test func emptySelectionInsertsOrRemovesPair() {
        let r = t(.bold, "a  b", 2, 0)                 // between words: an empty pair
        #expect(r == ("a **** b", NSRange(location: 4, length: 0)))
        #expect(t(.bold, r.0, 4, 0) == ("a  b", NSRange(location: 2, length: 0)))
        #expect(t(.italic, "a ** b", 3, 0) == ("a  b", NSRange(location: 2, length: 0)))
    }

    @Test func multiLineWrapsEachLine() {
        #expect(t(.italic, "one\n\ntwo", 0, 8).0 == "*one*\n\n*two*")
    }

    @Test func whitespaceOnlySelectionIsUnchanged() {
        #expect(t(.bold, "a   b", 1, 3).0 == "a   b")
    }
}

@Suite("Find")
struct FindTests {
    let clock = ManualClock()

    @Test func findsInActiveThenParkedCaseAndDiacriticInsensitive() {
        var doc = makeDocument(["Café one", "nothing", "CAFE two cafe"], clock: clock)
        doc.parked = [Block.withText("parked café", at: clock.now(), origin: nil)]
        let matches = doc.findMatches("cafe")
        #expect(matches.map(\.blockID) == [doc.blocks[0].id, doc.blocks[2].id, doc.blocks[2].id, doc.parked[0].id])
        #expect(matches[1].range == NSRange(location: 0, length: 4))
        #expect(matches[2].range == NSRange(location: 9, length: 4))
        #expect(matches[3].list == .parked)
    }

    @Test func ignoresTrashOlderVersionsAndEmptyQuery() throws {
        var doc = makeDocument(["old text", "B"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.newVersion(blockID: id, creation: .blank, clock: clock)
        _ = doc.setCurrentText("new", blockID: id, clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)
        #expect(doc.findMatches("old").isEmpty)
        #expect(doc.findMatches("B").isEmpty)
        #expect(doc.findMatches("").isEmpty)
    }

    @Test func focusModeSetting() {
        var doc = makeDocument(["A"], clock: clock)
        let on = doc.setFocusMode(true)
        let again = doc.setFocusMode(true)
        #expect(on && !again && doc.settings.focusMode)
    }
}
