import Foundation
import Testing
@testable import WritingCore

@Suite("Chapters")
struct ChapterTests {
    let clock = ManualClock()

    /// "# X" makes a heading, anything else a text block.
    func document(_ items: [String]) -> WritingDocument {
        var doc = WritingDocument(createdAt: clock.now())
        doc.blocks = items.map {
            $0.hasPrefix("# ") ? .chapter(title: String($0.dropFirst(2)), at: clock.now())
                : .withText($0, at: clock.now(), origin: nil)
        }
        return doc
    }

    @Test func rangesAndHeadings() {
        let doc = document(["intro", "# One", "a", "b", "# Two", "# Three", "c"])
        #expect(doc.chapterRange(headingID: doc.blocks[1].id) == 1..<4)
        #expect(doc.chapterRange(headingID: doc.blocks[4].id) == 4..<5)
        #expect(doc.chapterRange(headingID: doc.blocks[5].id) == 5..<7)
        #expect(doc.chapterRange(headingID: doc.blocks[0].id) == nil)       // not a heading
        #expect(doc.chapterHeading(at: 0) == nil)
        #expect(doc.chapterHeading(at: 3)?.chapterTitle == "One")
        #expect(doc.chapterHeading(at: 4)?.chapterTitle == "Two")
    }

    @Test func insertedHeadingIsPristineUntilTitled() {
        var doc = document(["a", "b"])
        let id = doc.insertChapter(at: 1, clock: clock)
        #expect(doc.blocks[1].isChapter && doc.blocks[1].isPristineEmpty)
        #expect(doc.prunedForSaving().texts == ["a", "b"])
        _ = doc.setCurrentText("Title", blockID: id, clock: clock)
        let removed = doc.removeIfPristine(blockID: id)
        #expect(!removed && doc.texts == ["a", "Title", "b"])
    }

    @Test func movingAHeadingMovesTheChapter() {
        var doc = document(["intro", "# One", "a", "# Two", "b", "c", "# Three", "d"])
        let one = doc.blocks[1].id, two = doc.blocks[3].id, three = doc.blocks[6].id
        let down = doc.moveBlock(blockID: one, by: 1, clock: clock)
        #expect(down && doc.texts == ["intro", "Two", "b", "c", "One", "a", "Three", "d"])
        let up = doc.moveBlock(blockID: three, by: -1, clock: clock)
        #expect(up && doc.texts == ["intro", "Two", "b", "c", "Three", "d", "One", "a"])
        let aboveIntro = doc.moveBlock(blockID: two, by: -1, clock: clock)   // would swallow the intro
        let pastEnd = doc.moveBlock(blockID: one, by: 1, clock: clock)
        #expect(!aboveIntro && !pastEnd)
    }

    @Test func droppedChaptersSnapToChapterBoundaries() {
        let start = document(["intro", "# One", "a", "# Two", "b", "c", "# Three", "d"])
        let three = start.blocks[6].id
        func dropped(_ id: UUID, at index: Int) -> [String]? {
            var doc = start
            return doc.moveBlock(blockID: id, to: .active, at: index, clock: clock) ? doc.texts : nil
        }
        let first = ["intro", "Three", "d", "One", "a", "Two", "b", "c"]
        #expect(dropped(three, at: 0) == first)                 // above the intro: after it
        #expect(dropped(three, at: 1) == first)
        #expect(dropped(three, at: 4) == ["intro", "One", "a", "Three", "d", "Two", "b", "c"])
        #expect(dropped(three, at: 5) == nil)                   // nearest boundary is where it is
        #expect(dropped(three, at: 7) == nil)
        #expect(dropped(start.blocks[1].id, at: 8) == ["intro", "Two", "b", "c", "Three", "d", "One", "a"])
    }

    @Test func aTextBlockMovesAcrossHeadingsOneStepAtATime() {
        var doc = document(["# One", "a", "# Two", "b"])
        let b = doc.blocks[3].id
        _ = doc.moveBlock(blockID: b, by: -1, clock: clock)
        #expect(doc.texts == ["One", "a", "b", "Two"])
        #expect(doc.chapterHeading(at: 2)?.chapterTitle == "One")
    }

    @Test func headingsAreNotParkedMergedOrDuplicated() {
        var doc = document(["a", "# One", "b"])
        let before = doc
        let heading = doc.blocks[1].id
        let parked = doc.park(blockID: heading, clock: clock)
        let next = doc.mergeWithNext(blockID: heading, clock: clock)
        let previous = doc.mergeWithPrevious(blockID: heading, clock: clock)
        let intoHeading = doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        let copy = doc.duplicateBlock(blockID: heading, clock: clock)
        #expect(!parked && next == nil && previous == nil && intoHeading == nil && copy == nil)
        #expect(doc == before)
    }

    @Test func trashingAHeadingKeepsItsBlocks() {
        var doc = document(["# One", "a", "# Two", "b"])
        let two = doc.blocks[2].id
        _ = doc.moveToTrash(blockID: two, clock: clock)
        #expect(doc.texts == ["One", "a", "b"])
        #expect(doc.chapterHeading(at: 2)?.chapterTitle == "One")
        _ = doc.restoreFromTrash(blockID: two, clock: clock)
        #expect(doc.texts == ["One", "a", "Two", "b"] && doc.blocks[2].isChapter)
    }

    @Test func splittingATitleMakesTheRestATextBlock() {
        var doc = document(["# One and more"])
        _ = doc.split(blockID: doc.blocks[0].id, at: 3, clock: clock)
        #expect(doc.texts == ["One", "and more"])
        #expect(doc.blocks.map(\.isChapter) == [true, false])
    }

    @Test func titlesHaveVersions() throws {
        var doc = document(["# One", "text"])
        let id = doc.blocks[0].id
        #expect(doc.newVersion(blockID: id, creation: .blank, clock: clock) != nil)
        doc.setCurrentText("Other title", blockID: id, clock: clock)
        #expect(doc.blocks[0].isChapter && doc.blocks[0].versions.map(\.text) == ["One", "Other title"])
        #expect(doc.finalCopyMarkdown.hasPrefix("## Other title"))
        #expect(DocumentStatistics(doc).versionCount == 1)                  // text blocks only
        #expect(try DocumentCoding.decode(DocumentCoding.encode(doc)).document.blocks[0].versions.count == 2)
        #expect(doc.switchVersion(blockID: id, by: -1, clock: clock) && doc.blocks[0].chapterTitle == "One")
        // Left blank, a new version goes away again; the title stays.
        #expect(doc.newVersion(blockID: id, creation: .blank, clock: clock) != nil)
        #expect(doc.prunedForSaving().blocks[0].versions.count == 2 && doc.prunedForSaving().blocks[0].chapterTitle == "One")
    }

    @Test func exportAndStatistics() {
        var doc = document(["intro", "# The *First*", "one two", "# Empty chapter"])
        _ = doc.insertChapter(at: 4, clock: clock)                 // untitled: left out
        #expect(doc.finalCopyMarkdown == "intro\n\n## The *First*\n\none two\n\n## Empty chapter")
        #expect(doc.finalCopyPlainText == "intro\n\nThe First\n\none two\n\nEmpty chapter")
        let stats = DocumentStatistics(doc)
        #expect(stats.blocks == 2 && stats.chapters == 2 && stats.versionCount == 2)
        #expect(stats.finalCopy.words == 7)
    }

    @Test func importTurnsHeadingsIntoChapters() {
        let items = TextImport.items(from: "intro\n# One\ntext\n\n## Two ##\n\n### Deeper\n#tag\n##\n## C#")
        #expect(items == [.init("intro"), .init("One", isChapter: true), .init("text"), .init("Two", isChapter: true),
                          .init("### Deeper\n#tag\n##"), .init("C#", isChapter: true)])
        let doc = document(["intro", "# One", "a", "# Two", "b"])
        let again = WritingDocument.imported(text: doc.exportText(.markdown), clock: clock)
        #expect(again.texts == doc.texts && again.blocks.map(\.isChapter) == doc.blocks.map(\.isChapter))
    }

    @Test func pastedHeadingsOnTheShelfBecomeText() {
        var doc = document(["a", "b"])
        let b = doc.blocks[1].id
        _ = doc.park(blockID: b, clock: clock)
        _ = doc.insertBlocks(fromText: "## One\n\ntext", after: b, clock: clock)
        #expect(doc.parked.map(\.currentVersion.text) == ["b", "One", "text"] && !doc.parked.contains(where: \.isChapter))
        _ = doc.insertBlocks(fromText: "## One\n\ntext", after: nil, clock: clock)
        #expect(doc.blocks.map(\.isChapter) == [false, true, false])
    }

    /// Only documents with chapters need the new format; others stay editable in older versions.
    @Test func schemaVersionDependsOnChapters() throws {
        func fileVersion(_ doc: WritingDocument) throws -> Int? {
            let object = try JSONSerialization.jsonObject(with: DocumentCoding.encode(doc))
            return (object as? [String: Any])?["schemaVersion"] as? Int
        }
        let plain = document(["a"])
        var chaptered = document(["# One", "a"])
        #expect(try fileVersion(plain) == 1)
        #expect(try fileVersion(chaptered) == 2)
        #expect(try DocumentCoding.decode(DocumentCoding.encode(plain)) == DecodedDocument(document: plain))
        #expect(try DocumentCoding.decode(DocumentCoding.encode(chaptered)) == DecodedDocument(document: chaptered))
        _ = chaptered.moveToTrash(blockID: chaptered.blocks[0].id, clock: clock)
        #expect(try fileVersion(chaptered) == 2)                    // it can still be restored
    }
}
