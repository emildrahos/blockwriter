import Foundation
import Testing
@testable import WritingCore

@Suite("AI blocks")
struct AIBlockTests {
    let clock = ManualClock()

    func document() -> WritingDocument { WritingDocument.imported(text: "intro\n\n## One\n\na\n\n## Two\n\nb", clock: clock) }
    func texts(_ doc: WritingDocument) -> [String] { doc.blocks.map(\.currentVersion.text) }

    @Test func goWhereTheyAreAskedTo() throws {
        let doc = document()
        func adding(_ text: String, _ place: AIBlockPlace) throws -> [String] {
            var copy = doc
            let ids = try copy.addAIBlocks(text, at: place, clock: clock)
            #expect(copy.blocks.filter(\.isNewFromAI).map(\.id) == ids && copy.blocksToReview == ids)
            return texts(copy)
        }
        let one = doc.shortID(doc.blocks[1].id), two = doc.shortID(doc.blocks[3].id), intro = doc.shortID(doc.blocks[0].id)
        #expect(try adding("x\n\ny", .after(one)) == ["intro", "One", "x", "y", "a", "Two", "b"])
        #expect(try adding("x", .before(two)) == ["intro", "One", "a", "x", "Two", "b"])
        #expect(try adding("x", .before(intro)) == ["x", "intro", "One", "a", "Two", "b"])
        #expect(try adding("## Three\n\nc", .end) == ["intro", "One", "a", "Two", "b", "Three", "c"])
        #expect(throws: WritingDocument.ReadingError.unknownBlock("nope")) { try adding("x", .after("nope")) }
        #expect(try adding(" \n", .end) == texts(doc))
    }

    @Test func dontCountAsWriting() throws {
        var doc = document()
        let before = doc
        clock.advance(by: 60)
        let ids = try doc.addAIBlocks("one two three\n\n## Chapter", at: .end, clock: clock)
        #expect(ids.count == 2 && doc.block(id: ids[1])?.isChapter == true)
        #expect(doc.lastEditedAt == before.lastEditedAt && doc.dailyLog == before.dailyLog && doc.activeWritingSeconds == before.activeWritingSeconds)
        #expect(DocumentStatistics(doc).writtenInTotal == DocumentStatistics(before).writtenInTotal)
        #expect(try DocumentCoding.decode(DocumentCoding.encode(doc)).document.blocksToReview == ids)
    }

    @Test func keepingAndRejecting() throws {
        var doc = document()
        let ids = try doc.addAIBlocks("x\n\ny", at: .end, clock: clock)
        let kept = doc.keepAIVersion(blockID: ids[0]), rejected = doc.rejectAIVersion(blockID: ids[1], clock: clock)
        #expect(kept && rejected && doc.blocksToReview.isEmpty)
        #expect(texts(doc).last == "x" && doc.trash.map(\.block.id) == [ids[1]])
        // Kept, it is a block like any other: a later AI version goes back to it.
        let block = try #require(doc.block(id: ids[0]))
        _ = doc.addAIVersions([AIVersionRequest(block: doc.shortID(block.id), rev: block.currentVersion.revision, text: "z")], onlyDiacritics: false, clock: clock)
        let back = doc.rejectAIVersion(blockID: ids[0], clock: clock)
        #expect(back && doc.block(id: ids[0])?.currentVersion.text == "x")
    }

    @Test func theEmptyBlockOfANewDocumentGivesWay() throws {
        var doc = WritingDocument.new(clock: clock)
        let empty = doc.blocks[0].id
        var focused = doc
        _ = try doc.addAIBlocks("x", at: .end, clock: clock)
        #expect(texts(doc) == ["x"])
        _ = try focused.addAIBlocks("x", at: .end, focused: empty, clock: clock)
        #expect(texts(focused) == ["", "x"])                    // the cursor is in it
        _ = focused.removeIfPristine(blockID: empty)
        #expect(texts(focused) == ["x"])
    }

    @Test func onTheShelfThereAreNoChapters() throws {
        var doc = document()
        doc.parked = [Block.withText("p", at: clock.now(), origin: nil)]
        let ids = try doc.addAIBlocks("## Title\n\nq", at: .after(doc.shortID(doc.parked[0].id)), clock: clock)
        #expect(doc.parked.map(\.currentVersion.text) == ["p", "Title", "q"] && !doc.parked.contains(where: \.isChapter))
        #expect(doc.blocksToReview == ids)
    }
}
