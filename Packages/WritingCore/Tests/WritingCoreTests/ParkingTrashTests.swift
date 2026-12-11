import Foundation
import Testing
@testable import WritingCore

extension WritingDocument {
    var parkedTexts: [String] { parked.map(\.currentVersion.text) }
}

@Suite("Parking")
struct ParkingTests {
    let clock = ManualClock()

    @Test func parkMovesToEndOfShelfKeepingEverything() throws {
        var doc = makeDocument(["A", "B", "C"], clock: clock)
        let b = doc.blocks[1].id
        _ = doc.newVersion(blockID: b, creation: .duplicate, clock: clock)
        doc.blocks[1].note = "note"
        doc.blocks[1].label = .sage
        let before = doc.blocks[1]
        clock.advance(by: 60)
        let parked = doc.park(blockID: b, clock: clock)
        #expect(parked)
        #expect(doc.texts == ["A", "C"])
        var expected = before
        expected.parkedFrom = ParkedOrigin(index: 1, afterBlockID: doc.blocks[0].id)
        #expect(doc.parked == [expected])                      // versions, note, label, timestamps intact
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func unparkWithoutOriginGoesToEndOrDropPosition() {
        var doc = makeDocument(["A", "B"], clock: clock)
        doc.parked = [Block.withText("P1", at: clock.now(), origin: nil), Block.withText("P2", at: clock.now(), origin: nil)]
        _ = doc.unpark(blockID: doc.parked[0].id, clock: clock)
        #expect(doc.texts == ["A", "B", "P1"])
        _ = doc.unpark(blockID: doc.parked[0].id, at: 1, clock: clock)
        #expect(doc.texts == ["A", "P2", "B", "P1"])
        #expect(doc.parked.isEmpty)
    }

    @Test func unparkReturnsToOriginalPosition() {
        var doc = makeDocument(["A", "B", "C", "D"], clock: clock)
        let c = doc.blocks[2].id
        _ = doc.park(blockID: c, clock: clock)
        #expect(doc.parked[0].parkedFrom == ParkedOrigin(index: 2, afterBlockID: doc.blocks[1].id))
        _ = doc.unpark(blockID: c, clock: clock)
        #expect(doc.texts == ["A", "B", "C", "D"])
        #expect(doc.blocks[2].parkedFrom == nil)
    }

    @Test func unparkFollowsTheBlockAboveWhenItMoved() {
        var doc = makeDocument(["A", "B", "C", "D"], clock: clock)
        let c = doc.blocks[2].id
        _ = doc.park(blockID: c, clock: clock)                      // A B D, C was after B
        _ = doc.moveBlock(blockID: doc.blocks[1].id, by: 1, clock: clock)   // A D B
        _ = doc.unpark(blockID: c, clock: clock)
        #expect(doc.texts == ["A", "D", "B", "C"])
    }

    @Test func unparkFallsBackToFormerIndexWhenTheBlockAboveIsGone() {
        var doc = makeDocument(["A", "B", "C", "D"], clock: clock)
        let c = doc.blocks[2].id
        _ = doc.park(blockID: c, clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)    // B gone: A D
        _ = doc.unpark(blockID: c, clock: clock)
        #expect(doc.texts == ["A", "D", "C"])                           // former index 2
    }

    @Test func unparkFirstBlockReturnsToTop() {
        var doc = makeDocument(["A", "B"], clock: clock)
        let a = doc.blocks[0].id
        _ = doc.park(blockID: a, clock: clock)
        _ = doc.unpark(blockID: a, clock: clock)
        #expect(doc.texts == ["A", "B"])
    }

    @Test func unparkingIntoAnEmptyDocumentReplacesThePlaceholder() {
        var doc = makeDocument(["Only"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.park(blockID: id, clock: clock)
        _ = doc.unpark(blockID: id, clock: clock)
        #expect(doc.texts == ["Only"])
    }

    @Test func parkedOriginRoundTripsAndOldFilesDecode() throws {
        var doc = makeDocument(["A", "B"], clock: clock)
        _ = doc.park(blockID: doc.blocks[1].id, clock: clock)
        let data = try DocumentCoding.encode(doc)
        let decoded = try DocumentCoding.decode(data).document
        #expect(decoded == doc)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"parkedFrom\""))
        #expect(json.components(separatedBy: "parkedFrom").count == 2)   // only on the parked block
    }

    @Test func dragBetweenListsAndWithinShelf() {
        var doc = makeDocument(["A", "B"], clock: clock)
        _ = doc.moveBlock(blockID: doc.blocks[0].id, to: .parked, at: 0, clock: clock)
        _ = doc.moveBlock(blockID: doc.blocks[0].id, to: .parked, at: 0, clock: clock)   // "B" before "A"
        #expect(doc.parkedTexts == ["B", "A"])
        _ = doc.moveBlock(blockID: doc.parked[0].id, to: .parked, at: 2, clock: clock)   // within shelf
        #expect(doc.parkedTexts == ["A", "B"])
    }

    @Test func parkingTheLastActiveBlockLeavesAnEmptyOne() {
        var doc = makeDocument(["Only"], clock: clock)
        _ = doc.park(blockID: doc.blocks[0].id, clock: clock)
        #expect(doc.blocks.count == 1 && doc.blocks[0].isPristineEmpty)
        #expect(doc.parkedTexts == ["Only"])
    }

    @Test func parkedBlocksAreExcludedFromFinalCopyAndCounts() {
        var doc = makeDocument(["A", "B"], clock: clock)
        _ = doc.park(blockID: doc.blocks[1].id, clock: clock)
        #expect(doc.finalCopyMarkdown == "A")
        #expect(DocumentStatistics(doc).finalCopy.words == 1)
        #expect(DocumentStatistics(doc).writtenInTotal == 2)
    }

    @Test func parkingDoesNotTouchVersionTimestamps() {
        var doc = makeDocument(["A", "B"], clock: clock)
        let versions = doc.blocks[0].versions
        clock.advance(by: 100)
        _ = doc.park(blockID: doc.blocks[0].id, clock: clock)
        _ = doc.unpark(blockID: doc.parked[0].id, clock: clock)
        #expect(doc.blocks[0].versions == versions)            // back at its original position
    }
}

@Suite("Trash restore & empty")
struct TrashRestoreTests {
    let clock = ManualClock()

    @Test func restorePutsBlockBackAtFormerIndex() throws {
        var doc = makeDocument(["A", "B", "C"], clock: clock)
        let b = doc.blocks[1].id
        _ = doc.moveToTrash(blockID: b, clock: clock)
        clock.advance(by: 10)
        let locRaw = doc.restoreFromTrash(blockID: b, clock: clock)
        let loc = try #require(locRaw)
        #expect(loc == BlockLocation(list: .active, index: 1))
        #expect(doc.texts == ["A", "B", "C"])
        #expect(doc.trash.isEmpty)
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func restoreClampsIndex() {
        var doc = makeDocument(["A", "B", "C"], clock: clock)
        let c = doc.blocks[2].id
        _ = doc.moveToTrash(blockID: c, clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)
        _ = doc.restoreFromTrash(blockID: c, clock: clock)        // former index 2, list has 1
        #expect(doc.texts == ["A", "C"])
    }

    @Test func restoreReturnsParkedBlockToShelf() {
        var doc = makeDocument(["A"], clock: clock)
        doc.parked = [Block.withText("P", at: clock.now(), origin: nil)]
        let p = doc.parked[0].id
        _ = doc.moveToTrash(blockID: p, clock: clock)
        #expect(doc.trash[0].wasParked)
        _ = doc.restoreFromTrash(blockID: p, clock: clock)
        #expect(doc.parkedTexts == ["P"] && doc.texts == ["A"])
    }

    @Test func restoreReplacesTheLonePlaceholderBlock() {
        var doc = makeDocument(["Only"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.moveToTrash(blockID: id, clock: clock)
        #expect(doc.blocks.count == 1 && doc.blocks[0].isPristineEmpty)
        _ = doc.restoreFromTrash(blockID: id, clock: clock)
        #expect(doc.texts == ["Only"])
    }

    @Test func restoreKeepsAllVersions() {
        var doc = makeDocument(["A", "B"], clock: clock)
        let a = doc.blocks[0].id
        _ = doc.newVersion(blockID: a, creation: .duplicate, clock: clock)
        let block = doc.blocks[0]
        _ = doc.moveToTrash(blockID: a, clock: clock)
        _ = doc.restoreFromTrash(blockID: a, clock: clock)
        #expect(doc.blocks[0] == block)
    }

    @Test func emptyTrashRemovesEverything() {
        var doc = makeDocument(["A", "B", "C"], clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[0].id, clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[0].id, clock: clock)
        let removed = doc.emptyTrash()
        #expect(removed == 2)
        #expect(doc.trash.isEmpty && doc.texts == ["C"])
    }
}

@Suite("Notes & labels")
struct NotesLabelsTests {
    let clock = ManualClock()

    @Test func noteAndLabelAreNotContentEdits() {
        var doc = makeDocument(["A"], clock: clock)
        let id = doc.blocks[0].id
        let edited = doc.lastEditedAt
        clock.advance(by: 100)
        let noted = doc.setNote("remember", blockID: id)
        let labelled = doc.setLabel(.ochre, blockID: id)
        let again = doc.setLabel(.ochre, blockID: id)
        #expect(noted && labelled && !again)
        #expect(doc.blocks[0].note == "remember" && doc.blocks[0].label == .ochre)
        #expect(doc.lastEditedAt == edited)
        let cleared = doc.setLabel(nil, blockID: id)
        #expect(cleared && doc.blocks[0].label == nil)
    }

    @Test func notesAreNeverExportedOrCounted() {
        var doc = makeDocument(["A"], clock: clock)
        _ = doc.setNote("secret words here", blockID: doc.blocks[0].id)
        #expect(doc.exportText(.markdown) == "A\n")
        #expect(DocumentStatistics(doc).writtenInTotal == 1)
    }
}
