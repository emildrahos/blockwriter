import Foundation
import Testing
@testable import WritingCore

/// Builds documents from plain strings for terse tests.
func makeDocument(_ texts: [String], clock: ManualClock) -> WritingDocument {
    var doc = WritingDocument(createdAt: clock.now())
    doc.blocks = texts.map { Block.withText($0, at: clock.now(), origin: nil) }
    return doc
}

extension WritingDocument {
    var texts: [String] { blocks.map(\.currentVersion.text) }
}

@Suite("Duplicate block")
struct DuplicateBlockTests {
    let clock = ManualClock()

    @Test func copiesTheCurrentTextAsAFreshV1Below() throws {
        var doc = makeDocument(["One", "Two"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = doc.setCurrentText("One, **again**\n", blockID: id, clock: clock)
        _ = doc.setLabel(.sage, blockID: id)
        _ = doc.setNote("check", blockID: id)
        let before = doc
        clock.advance(by: 60)
        let copyID = doc.duplicateBlock(blockID: id, clock: clock)

        #expect(doc.texts == ["One, **again**\n", "One, **again**\n", "Two"])
        #expect(doc.blocks[0] == before.blocks[0])                 // the original is untouched
        let copy = doc.blocks[1]
        #expect(copy.id == copyID && copy.id != id)
        #expect(copy.versions.count == 1 && copy.currentVersion.number == 1)
        #expect(copy.currentVersion.id != before.blocks[0].currentVersionID)
        #expect(copy.label == .sage && copy.note == "check")
        #expect(copy.createdAt == clock.now() && copy.currentVersion.firstEditedAt == clock.now())
        #expect(doc.lastEditedAt == clock.now())
        #expect(doc.activeWritingSeconds == before.activeWritingSeconds && doc.dailyLog == before.dailyLog)
    }

    @Test func parkedBlocksAreCopiedOnTheShelf() {
        var doc = makeDocument(["A", "B"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.park(blockID: id, clock: clock)
        let copyID = doc.duplicateBlock(blockID: id, clock: clock)
        #expect(doc.texts == ["B"] && doc.parked.map(\.id) == [id, copyID])
    }

    @Test func emptyUnknownAndTrashedBlocksAreNotCopied() {
        var doc = makeDocument(["A"], clock: clock)
        let emptyID = doc.insertEmptyBlock(at: 1, clock: clock)
        let trashedID = doc.blocks[0].id
        _ = doc.moveToTrash(blockID: trashedID, clock: clock)
        let before = doc
        for id in [emptyID, trashedID, UUID()] {
            let copyID = doc.duplicateBlock(blockID: id, clock: clock)
            #expect(copyID == nil)
        }
        #expect(doc == before)
    }
}

@Suite("Split")
struct SplitTests {
    let clock = ManualClock()

    @Test func splitInTheMiddleTrimsWhitespace() throws {
        var doc = makeDocument(["First thought.  Second thought."], clock: clock)
        let original = doc.blocks[0]
        clock.advance(by: 60)
        let resultRaw = doc.split(blockID: original.id, at: 15, clock: clock)
        let result = try #require(resultRaw)

        #expect(doc.texts == ["First thought.", "Second thought."])
        #expect(!result.newBlockIsEmpty)
        let upper = doc.blocks[0].currentVersion
        #expect(upper.id == original.currentVersionID)            // same version, edited
        #expect(upper.lastEditedAt == clock.now())
        #expect(upper.firstEditedAt == original.currentVersion.firstEditedAt)

        let lower = doc.blocks[1]
        #expect(lower.id == result.newBlockID)
        #expect(lower.origin == .splitFrom(original.id))
        #expect(lower.versions.count == 1 && lower.currentVersion.number == 1)
        #expect(lower.createdAt == clock.now())
        #expect(lower.currentVersion.firstEditedAt == clock.now())
        #expect(lower.currentVersion.lastEditedAt == clock.now())
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func splitTrimsNewlinesAroundTheCut() throws {
        var doc = makeDocument(["One\n\n\nTwo"], clock: clock)
        doc.split(blockID: doc.blocks[0].id, at: 4, clock: clock)
        #expect(doc.texts == ["One", "Two"])
    }

    @Test func splitAtEndCreatesPristineEmptyBlock() throws {
        var doc = makeDocument(["Done."], clock: clock)
        let before = doc.blocks[0].currentVersion
        clock.advance(by: 5)
        let resultRaw = doc.split(blockID: doc.blocks[0].id, at: 5, clock: clock)
        let result = try #require(resultRaw)
        #expect(result.newBlockIsEmpty)
        #expect(doc.texts == ["Done.", ""])
        #expect(doc.blocks[1].isPristineEmpty)                     // §11: firstEditedAt == nil
        #expect(doc.blocks[0].currentVersion == before)           // upper untouched
    }

    @Test func returnOnEmptyTrailingLineIsSplitBeforeTheNewline() throws {
        // "Text\n" with the cursor on the empty last line, Return pressed: split at the end.
        var doc = makeDocument(["Text\n"], clock: clock)
        let resultRaw = doc.split(blockID: doc.blocks[0].id, at: 5, clock: clock)
        let result = try #require(resultRaw)
        #expect(doc.texts == ["Text", ""])
        #expect(result.newBlockIsEmpty)
        #expect(doc.blocks[0].currentVersion.lastEditedAt == clock.now())   // trailing newline removed = edit
    }

    @Test func splitAtStartLeavesEmptyEditedUpper() throws {
        var doc = makeDocument(["Everything"], clock: clock)
        doc.split(blockID: doc.blocks[0].id, at: 0, clock: clock)
        #expect(doc.texts == ["", "Everything"])
        #expect(!doc.blocks[0].isPristineEmpty)                     // it has history: kept
    }

    @Test func splitLeavesOtherVersionsUntouched() throws {
        var doc = makeDocument(["v1 text"], clock: clock)
        var v2 = Version(number: 2, text: "v2 part one. part two", basedOnVersionID: doc.blocks[0].currentVersionID,
                         creation: .duplicate, createdAt: clock.now())
        v2.firstEditedAt = clock.now()
        doc.blocks[0].versions.append(v2)
        doc.blocks[0].currentVersionID = v2.id
        doc.split(blockID: doc.blocks[0].id, at: 12, clock: clock)
        #expect(doc.blocks[0].versions[0].text == "v1 text")
        #expect(doc.blocks[0].versions[1].text == "v2 part one.")
        #expect(doc.blocks[1].currentVersion.text == "part two")
    }

    @Test func splitUsesUTF16Offsets() throws {
        var doc = makeDocument(["Žluťoučký 👋🏽 kůň"], clock: clock)
        let offset = ("Žluťoučký 👋🏽" as NSString).length
        doc.split(blockID: doc.blocks[0].id, at: offset, clock: clock)
        #expect(doc.texts == ["Žluťoučký 👋🏽", "kůň"])
    }

    @Test func splitInsertsDirectlyBelowInTheSameList() throws {
        var doc = makeDocument(["a", "b c", "d"], clock: clock)
        doc.split(blockID: doc.blocks[1].id, at: 1, clock: clock)
        #expect(doc.texts == ["a", "b", "c", "d"])

        doc.parked = [Block.withText("p q", at: clock.now(), origin: nil)]
        doc.split(blockID: doc.parked[0].id, at: 1, clock: clock)
        #expect(doc.parked.map(\.currentVersion.text) == ["p", "q"])
        #expect(doc.blocks.count == 4)
    }

    @Test func splitUnknownBlockReturnsNil() {
        var doc = makeDocument(["a"], clock: clock)
        let r1 = doc.split(blockID: UUID(), at: 0, clock: clock)
        #expect(r1 == nil)
    }
}

@Suite("Merge")
struct MergeTests {
    let clock = ManualClock()

    @Test func mergeWithNextJoinsWithBlankLineAndTrashesLower() throws {
        var doc = makeDocument(["Upper", "Lower", "Other"], clock: clock)
        let upper = doc.blocks[0], lower = doc.blocks[1]
        clock.advance(by: 30)
        let resultRaw = doc.mergeWithNext(blockID: upper.id, clock: clock)
        let result = try #require(resultRaw)

        #expect(doc.texts == ["Upper\n\nLower", "Other"])
        #expect(result == MergeResult(blockID: upper.id, joinOffset: 7))
        #expect(doc.blocks[0].currentVersion.id == upper.currentVersionID)
        #expect(doc.blocks[0].currentVersion.lastEditedAt == clock.now())

        #expect(doc.trash.count == 1)
        #expect(doc.trash[0].block == lower)                        // with all its versions
        #expect(doc.trash[0].formerIndex == 1)
        #expect(!doc.trash[0].wasParked)
        #expect(doc.trash[0].trashedAt == clock.now())
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func mergeWithPrevious() throws {
        var doc = makeDocument(["A", "B"], clock: clock)
        let resultRaw = doc.mergeWithPrevious(blockID: doc.blocks[1].id, clock: clock)
        let result = try #require(resultRaw)
        #expect(doc.texts == ["A\n\nB"])
        #expect(result.joinOffset == 3)
    }

    @Test func mergeAtListEdgesReturnsNil() {
        var doc = makeDocument(["A", "B"], clock: clock)
        let r2 = doc.mergeWithNext(blockID: doc.blocks[1].id, clock: clock)
        #expect(r2 == nil)
        let r3 = doc.mergeWithPrevious(blockID: doc.blocks[0].id, clock: clock)
        #expect(r3 == nil)
        #expect(doc.texts == ["A", "B"])
    }

    @Test func mergeWithEmptySideHasNoSeparator() throws {
        var doc = makeDocument(["A", ""], clock: clock)
        doc.blocks[1].currentVersion.firstEditedAt = clock.now()     // typed and cleared
        let rRaw = doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        let r = try #require(rRaw)
        #expect(doc.texts == ["A"])
        #expect(r.joinOffset == 1)
        #expect(doc.trash.count == 1)                                // had history: kept in trash

        var doc2 = makeDocument(["", "B"], clock: clock)
        let r2Raw = doc2.mergeWithNext(blockID: doc2.blocks[0].id, clock: clock)
        let r2 = try #require(r2Raw)
        #expect(doc2.texts == ["B"])
        #expect(r2.joinOffset == 0)
    }

    @Test func mergingAPristineBlockDiscardsIt() throws {
        var doc = makeDocument(["A"], clock: clock)
        doc.blocks.append(Block.empty(at: clock.now()))
        doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        #expect(doc.texts == ["A"])
        #expect(doc.trash.isEmpty)
    }

    @Test func mergeInParkedListRecordsWasParked() throws {
        var doc = makeDocument(["A"], clock: clock)
        doc.parked = ["P1", "P2"].map { Block.withText($0, at: clock.now(), origin: nil) }
        doc.mergeWithNext(blockID: doc.parked[0].id, clock: clock)
        #expect(doc.parked.map(\.currentVersion.text) == ["P1\n\nP2"])
        #expect(doc.trash[0].wasParked)
    }

    @Test func mergedTrashIsNewestFirst() throws {
        var doc = makeDocument(["A", "B", "C"], clock: clock)
        let b = doc.blocks[1].id, c = doc.blocks[2].id
        doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        #expect(doc.trash.map(\.block.id) == [c, b])
    }
}

@Suite("Create, trash, reorder, empty rule")
struct BlockListTests {
    let clock = ManualClock()

    @Test func insertEmptyBlock() throws {
        var doc = makeDocument(["a", "b"], clock: clock)
        let id = doc.insertEmptyBlock(at: 1, clock: clock)
        #expect(doc.blocks[1].id == id && doc.blocks[1].isPristineEmpty)
        let id2Raw = doc.insertEmptyBlock(below: doc.blocks[2].id, clock: clock)
        let id2 = try #require(id2Raw)
        #expect(doc.blocks.last?.id == id2)
        doc.insertEmptyBlock(at: 99, clock: clock)
        #expect(doc.blocks.count == 5)
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func moveToTrashRecordsPosition() throws {
        var doc = makeDocument(["a", "b", "c"], clock: clock)
        let b = doc.blocks[1]
        clock.advance(by: 9)
        let moved = doc.moveToTrash(blockID: b.id, clock: clock)
        #expect(moved)
        #expect(doc.texts == ["a", "c"])
        #expect(doc.trash == [TrashedBlock(block: b, trashedAt: clock.now(), formerIndex: 1, wasParked: false)])
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func trashingParkedBlock() throws {
        var doc = makeDocument(["a"], clock: clock)
        doc.parked = [Block.withText("p", at: clock.now(), origin: nil)]
        doc.moveToTrash(blockID: doc.parked[0].id, clock: clock)
        #expect(doc.parked.isEmpty)
        #expect(doc.trash[0].wasParked && doc.trash[0].formerIndex == 0)
    }

    @Test func trashingLastActiveBlockLeavesAFreshEmptyOne() throws {
        var doc = makeDocument(["only"], clock: clock)
        doc.moveToTrash(blockID: doc.blocks[0].id, clock: clock)
        #expect(doc.blocks.count == 1 && doc.blocks[0].isPristineEmpty)
        #expect(doc.trash.count == 1)
    }

    @Test func trashingPristineBlockDiscardsIt() throws {
        var doc = makeDocument(["a"], clock: clock)
        doc.blocks.append(Block.empty(at: clock.now()))
        doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)
        #expect(doc.blocks.count == 1 && doc.trash.isEmpty)
    }

    @Test func moveUpAndDown() throws {
        var doc = makeDocument(["a", "b", "c"], clock: clock)
        let versionsBefore = doc.blocks.map(\.versions)
        let c = doc.blocks[2].id
        clock.advance(by: 3)
        let r4 = doc.moveBlock(blockID: c, by: -1, clock: clock)
        #expect(r4)
        #expect(doc.texts == ["a", "c", "b"])
        let r5 = doc.moveBlock(blockID: c, by: -1, clock: clock)
        #expect(r5)
        let atTop = doc.moveBlock(blockID: c, by: -1, clock: clock)
        #expect(!atTop)   // already at top
        #expect(doc.texts == ["c", "a", "b"])
        #expect(doc.lastEditedAt == clock.now())
        #expect(Set(doc.blocks.map(\.versions).map { $0[0].id }) == Set(versionsBefore.map { $0[0].id }))
        #expect(doc.blocks.flatMap(\.versions).allSatisfy { $0.lastEditedAt == versionsBefore[0][0].lastEditedAt })
    }

    @Test func moveToOffsetUsesDropSemantics() throws {
        var doc = makeDocument(["a", "b", "c", "d"], clock: clock)
        doc.moveBlock(blockID: doc.blocks[0].id, toOffset: 2, clock: clock)   // before "c"
        #expect(doc.texts == ["b", "a", "c", "d"])
        doc.moveBlock(blockID: doc.blocks[3].id, toOffset: 0, clock: clock)
        #expect(doc.texts == ["d", "b", "a", "c"])
        doc.moveBlock(blockID: doc.blocks[0].id, toOffset: 4, clock: clock)   // to end
        #expect(doc.texts == ["b", "a", "c", "d"])
        let noop = doc.moveBlock(blockID: doc.blocks[1].id, toOffset: 2, clock: clock)
        #expect(!noop)
    }

    @Test func pristineBlockIsRemovedButNotTheLastOne() throws {
        var doc = WritingDocument.new(clock: clock)
        let first = doc.blocks[0].id
        let removedLast = doc.removeIfPristine(blockID: first)
        #expect(!removedLast)   // last active block stays
        let second = doc.insertEmptyBlock(at: 1, clock: clock)
        let r6 = doc.removeIfPristine(blockID: second)
        #expect(r6)
        #expect(doc.blocks.map(\.id) == [first])
    }

    @Test func typedBlockIsNotRemoved() throws {
        var doc = makeDocument(["a"], clock: clock)
        let id = doc.insertEmptyBlock(at: 1, clock: clock)
        doc.setCurrentText("x", blockID: id, clock: clock)
        doc.setCurrentText("", blockID: id, clock: clock)
        let removedTyped = doc.removeIfPristine(blockID: id)
        #expect(!removedTyped)   // typed then cleared: kept
    }

    @Test func savingPrunesPristineBlocks() throws {
        var doc = makeDocument(["a"], clock: clock)
        doc.insertEmptyBlock(at: 0, clock: clock)
        doc.parked = [Block.empty(at: clock.now())]
        let pruned = doc.prunedForSaving()
        #expect(pruned.texts == ["a"])
        #expect(pruned.parked.isEmpty)
        #expect(WritingDocument.new(clock: clock).prunedForSaving().blocks.count == 1)
    }

    @Test func outlineTitle() {
        let b = Block.withText("\n  **Bold** start\nsecond", at: clock.now(), origin: nil)
        #expect(b.outlineTitle == "Bold start")
        #expect(Block.empty(at: clock.now()).outlineTitle == "")
    }
}
