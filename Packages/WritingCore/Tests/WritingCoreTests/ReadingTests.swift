import Foundation
import Testing
@testable import WritingCore

@Suite("Reading for AI apps")
struct ReadingTests {
    let clock = ManualClock()

    func document() -> WritingDocument {
        var doc = WritingDocument.imported(text: "## One\n\nfirst\n\nsecond", clock: clock)
        doc.parked = [Block.withText("set aside", at: clock.now(), origin: nil)]
        doc.blocks[1].note = "private note"
        return doc
    }

    @Test func blocksComeInOrderWithTheirIDs() throws {
        let doc = document()
        let text = try doc.reading()
        let id = doc.shortID(doc.blocks[1].id)
        #expect(id.count == 8)
        #expect(text.hasPrefix("<chapter id=\"\(doc.shortID(doc.blocks[0].id))\" rev=\"\(doc.blocks[0].currentVersion.revision)\" version=\"1\" versions=\"1\">One</chapter>\n<block id=\"\(id)\" rev=\"\(doc.blocks[1].currentVersion.revision)\" version=\"1\" versions=\"1\">\nfirst\n</block>"))
        #expect(!text.contains("private note") && !text.contains("set aside") && text.contains("1 parked block not shown"))
        #expect(try doc.reading(includeParked: true).contains("parked=\"true\">\nset aside"))
        #expect(doc.block(shortID: id.uppercased())?.id == doc.blocks[1].id)
    }

    @Test func showsWhereTheUserIs() throws {
        var doc = document()
        let id = doc.blocks[1].id
        let editing = WritingDocument.ReadingFocus(blockID: id, isEditing: true, selection: NSRange(location: 1, length: 3))
        let text = try doc.reading(focus: editing)
        #expect(text.components(separatedBy: " focus=").count == 2 && text.contains("focus=\"editing\">\nfirst"))
        #expect(try !doc.reading().contains("focus="))
        let focused = try #require(doc.readingFocus(editing))
        #expect(focused.hasPrefix("In the chapter \"One\" (id \(doc.shortID(doc.blocks[0].id))).\n<block id=\"\(doc.shortID(id))\""))
        #expect(focused.hasSuffix("<marked_text>irs</marked_text>") && !focused.contains("private note"))

        let selected = try #require(doc.readingFocus(.init(blockID: id, isEditing: false, selection: NSRange(location: 0, length: 2))))
        #expect(selected.contains("focus=\"selected\"") && !selected.contains("marked_text"))
        #expect(doc.readingFocus(.init(blockID: doc.parked[0].id, isEditing: false))?.hasPrefix("<block") == true)
        #expect(doc.readingFocus(.init(blockID: doc.blocks[0].id, isEditing: true))?.hasPrefix("<chapter") == true)
        #expect(doc.readingFocus(.init(blockID: UUID(), isEditing: true)) == nil)
        // A selection that no longer fits the text is left out.
        doc.setCurrentText("x", blockID: id, clock: clock)
        #expect(doc.readingFocus(editing)?.contains("marked_text") == false)
    }

    @Test func longDocumentsComeInPartsWithoutGaps() throws {
        var doc = document()
        doc.blocks = (0..<50).map { Block.withText("text \($0) " + String(repeating: "x", count: 100), at: clock.now(), origin: nil) }
        doc.parked = []
        var start: String?
        var seen = "", parts = 0
        repeat {
            let part = try doc.reading(startAt: start, partLength: 1000)
            seen += part
            parts += 1
            start = part.firstMatch(of: /start_at "([0-9a-f-]+)"/).map { String($0.1) }
        } while start != nil && parts < 100
        #expect(parts > 5)
        for n in 0..<50 { #expect(seen.components(separatedBy: "text \(n) ").count == 2) }
        // A single block longer than a part still comes whole.
        #expect(try doc.reading(partLength: 10).contains("text 0 "))
    }

    @Test func versionsOfABlock() throws {
        var doc = document()
        let id = doc.blocks[1].id
        _ = doc.newVersion(blockID: id, creation: .duplicate, clock: clock)
        doc.setCurrentText("rewritten", blockID: id, clock: clock)
        let text = try doc.readingVersions(of: doc.shortID(id))
        #expect(text == "<version number=\"1\">\nfirst\n</version>\n<version number=\"2\" current=\"true\">\nrewritten\n</version>")
        #expect(throws: WritingDocument.ReadingError.unknownBlock("nope")) { try doc.readingVersions(of: "nope") }
        #expect(throws: WritingDocument.ReadingError.unknownBlock("nope")) { try doc.reading(startAt: "nope") }
    }
}
