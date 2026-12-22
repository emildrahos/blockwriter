import Foundation
import Testing
@testable import WritingCore

@Suite("Import splitting")
struct ImportSplittingTests {
    @Test func blankLinesSeparateBlocks() {
        #expect(TextImport.items(from: "One\n\nTwo\n\n\n\nThree").map(\.text) == ["One", "Two", "Three"])
    }

    @Test func singleNewlinesStayInsideABlock() {
        #expect(TextImport.items(from: "Line one\nline two\n\nNext").map(\.text) == ["Line one\nline two", "Next"])
    }

    @Test func whitespaceOnlyLinesCountAsBlank() {
        #expect(TextImport.items(from: "A\n  \t \nB").map(\.text) == ["A", "B"])
    }

    @Test func windowsAndOldMacLineEndings() {
        #expect(TextImport.items(from: "A\r\n\r\nB\r\nb2\rC\r\rD").map(\.text) == ["A", "B\nb2\nC", "D"])
    }

    @Test func surroundingWhitespaceAndEmptyInput() {
        #expect(TextImport.items(from: "\n\n  Indented start\n\n").map(\.text) == ["Indented start"])
        #expect(TextImport.items(from: "").map(\.text).isEmpty)
        #expect(TextImport.items(from: "\n \n\n").map(\.text).isEmpty)
    }

    @Test func markdownAndCzechKeptVerbatim() {
        #expect(TextImport.items(from: "**Tučně** a *kurzíva*\n\nDalší").map(\.text) == ["**Tučně** a *kurzíva*", "Další"])
    }
}

@Suite("Import & paste as blocks")
struct ImportTests {
    let clock = ManualClock()

    @Test func importedDocument() {
        let doc = WritingDocument.imported(text: "One\n\nTwo", title: "Notes", clock: clock)
        #expect(doc.title == "Notes")
        #expect(doc.texts == ["One", "Two"])
        for block in doc.blocks {
            #expect(block.origin == .imported)
            #expect(block.versions.count == 1 && block.currentVersion.number == 1)
            #expect(block.createdAt == clock.now())
            #expect(block.currentVersion.firstEditedAt == clock.now())
            #expect(block.currentVersion.lastEditedAt == clock.now())
        }
        #expect(doc.firstEditedAt == clock.now() && doc.lastEditedAt == clock.now())
        #expect(doc.activeWritingSeconds == 0)
    }

    @Test func importingNothingGivesOneEmptyBlock() {
        let doc = WritingDocument.imported(text: "\n\n", clock: clock)
        #expect(doc.blocks.count == 1 && doc.blocks[0].isPristineEmpty)
        #expect(doc.firstEditedAt == nil)
    }

    @Test func pasteAsBlocksAfterFocusedBlock() {
        var doc = makeDocument(["A", "B"], clock: clock)
        clock.advance(by: 10)
        let ids = doc.insertBlocks(fromText: "X\n\nY", after: doc.blocks[0].id, clock: clock)
        #expect(ids.count == 2)
        #expect(doc.texts == ["A", "X", "Y", "B"])
        #expect(doc.blocks[1].origin == .imported)
        #expect(doc.lastEditedAt == clock.now())
    }

    @Test func pasteAsBlocksWithoutFocusAppends() {
        var doc = makeDocument(["A"], clock: clock)
        _ = doc.insertBlocks(fromText: "X", after: nil, clock: clock)
        #expect(doc.texts == ["A", "X"])
    }

    @Test func pasteAsBlocksIntoParkedList() {
        var doc = makeDocument(["A"], clock: clock)
        doc.parked = [Block.withText("P", at: clock.now(), origin: nil)]
        _ = doc.insertBlocks(fromText: "X", after: doc.parked[0].id, clock: clock)
        #expect(doc.parked.map(\.currentVersion.text) == ["P", "X"])
        #expect(doc.texts == ["A"])
    }

    @Test func pastingNothingChangesNothing() {
        var doc = makeDocument(["A"], clock: clock)
        let before = doc
        let ids = doc.insertBlocks(fromText: " \n\n ", after: nil, clock: clock)
        #expect(ids.isEmpty && doc == before)
    }
}

@Suite("Export")
struct ExportTests {
    let clock = ManualClock()

    @Test func markdownKeepsMarkersAndSeparatesBlocks() {
        var doc = makeDocument(["The **first** block.\nSecond line.", "  ", "*Second* block. "], clock: clock)
        doc.parked = [Block.withText("parked", at: clock.now(), origin: nil)]
        #expect(doc.exportText(.markdown) == "The **first** block.\nSecond line.\n\n*Second* block.\n")
    }

    @Test func plainTextStripsMarkers() {
        let doc = makeDocument(["The **first** _one_.", "snake_case stays, 5 * 3 too"], clock: clock)
        #expect(doc.exportText(.plainText) == "The first one.\n\nsnake_case stays, 5 * 3 too\n")
    }

    @Test func exportUsesCurrentVersionsAndIgnoresReferencesAndTrash() {
        var doc = makeDocument(["Old", "Trashed"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.newVersion(blockID: id, creation: .blank, clock: clock)
        doc.setCurrentText("New", blockID: id, clock: clock)
        _ = doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)
        #expect(doc.exportText(.markdown) == "New\n")
    }

    @Test func emptyDocumentExportsEmptyFile() {
        #expect(WritingDocument.new(clock: clock).exportText(.markdown) == "")
    }

    @Test func importExportRoundTrip() {
        let text = "One **bold**\nline\n\nTwo\n"
        let doc = WritingDocument.imported(text: text, clock: clock)
        #expect(doc.exportText(.markdown) == text)
    }
}
