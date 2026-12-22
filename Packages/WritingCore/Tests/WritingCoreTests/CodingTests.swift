import Foundation
import Testing
@testable import WritingCore

@Suite("JSON round-trip & file format")
struct CodingTests {
    let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000.123))

    /// Files the app would never write, but which used to crash it.
    @Test func damagedDocumentsAreRepaired() throws {
        var doc = sampleDocument()
        doc.blocks[0].versions = []                                  // no text at all
        doc.blocks[0].note = "keep me"
        doc.blocks[1].currentVersionID = UUID()                      // names no version
        doc.parked[0].id = doc.blocks[1].id                          // the same id twice
        doc.trash[0].block.versions = []
        let back = try DocumentCoding.decode(DocumentCoding.encode(doc)).document
        #expect(back.blocks[0].currentVersion.text == "" && back.prunedForSaving().blocks[0].note == "keep me")
        #expect(back.blocks[1].currentVersion.text == "Second, rewritten")
        #expect(back.parked[0].currentVersion.text == "Parked idea")
        #expect(back.trash[0].block.versions.count == 1)
        let ids = (back.blocks + back.parked + back.trash.map(\.block)).map(\.id)
        #expect(Set(ids).count == ids.count && back.blocks[1].id == doc.blocks[1].id)
        #expect(sampleDocument().repaired().blocks.count == 2)
    }

    @Test func repairLeavesValidDocumentsAlone() {
        let doc = sampleDocument()
        #expect(doc.repaired() == doc)
    }

    func sampleDocument() -> WritingDocument {
        var doc = WritingDocument.new(clock: clock)
        doc.title = "Sample"
        let first = doc.blocks[0].id
        clock.advance(by: 10)
        doc.setCurrentText("Ahoj *světe*, **příliš** žluťoučký kůň.", blockID: first, clock: clock)

        var second = Block.withText("Second block", at: clock.now(), origin: .splitFrom(first))
        second.note = "a note"
        second.label = .ochre
        let v2 = Version(number: 2, text: "Second, rewritten", basedOnVersionID: second.versions[0].id,
                         creation: .duplicate, createdAt: clock.now(), activeWritingSeconds: 12.5)
        second.versions.append(v2)
        second.currentVersionID = v2.id
        second.referenceVersionID = second.versions[0].id
        doc.blocks.append(second)

        doc.parked = [Block.withText("Parked idea", at: clock.now(), origin: .imported)]
        doc.trash = [TrashedBlock(block: Block.empty(at: clock.now()), trashedAt: clock.now(), formerIndex: 3, wasParked: true)]
        doc.activeWritingSeconds = 42
        doc.dailyLog = [DayLog(day: "2027-01-15", seconds: 42, wordsAdded: 7)]
        doc.settings = DocumentSettings(hideAllReferences: true, focusMode: false)
        return doc
    }

    @Test func roundTripPreservesEverything() throws {
        let doc = sampleDocument()
        let data = try DocumentCoding.encode(doc)
        let decoded = try DocumentCoding.decode(data)
        #expect(decoded.document == doc)
        #expect(!decoded.isReadOnly)
    }

    @Test func encodingIsDeterministic() throws {
        let doc = sampleDocument()
        let a = try DocumentCoding.encode(doc)
        let b = try DocumentCoding.encode(try DocumentCoding.decode(a).document)
        #expect(a == b)
    }

    @Test func jsonIsReadableWithSortedKeysAndUTCDates() throws {
        let json = String(decoding: try DocumentCoding.encode(sampleDocument()), as: UTF8.self)
        #expect(json.contains("\n  \"activeWritingSeconds\""))      // pretty-printed
        #expect(json.contains("\"createdAt\" : \"2027-01-15T08:00:00.123Z\""))  // ISO-8601 UTC, ms
        #expect(json.contains("\"kind\" : \"splitFrom\""))          // readable origin
        #expect(json.contains("\"creation\" : \"duplicate\""))
        let blocksKey = try #require(json.range(of: "\"blocks\""))
        let titleKey = try #require(json.range(of: "\"title\""))
        #expect(blocksKey.lowerBound < titleKey.lowerBound)          // sorted keys
    }

    @Test func datesAreExactToTheMillisecond() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000.987654).millisecondPrecision
        let text = DocumentCoding.formatDate(date)
        #expect(text == "2027-01-15T08:00:00.988Z")
        #expect(DocumentCoding.parseDate(text) == date)
        #expect(DocumentCoding.parseDate("2027-01-15T08:00:00Z") == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(DocumentCoding.parseDate("2027-01-15T08:00:00.5Z") == Date(timeIntervalSince1970: 1_800_000_000.5))
        #expect(DocumentCoding.parseDate("garbage") == nil)
        let old = Date(timeIntervalSinceReferenceDate: -1.5)   // before 2001, negative interval
        #expect(DocumentCoding.parseDate(DocumentCoding.formatDate(old)) == old)
    }

    @Test func newerSchemaOpensReadOnly() throws {
        var dict = try #require(JSONSerialization.jsonObject(with: DocumentCoding.encode(sampleDocument())) as? [String: Any])
        dict["schemaVersion"] = WritingDocument.currentSchemaVersion + 1
        dict["someFutureField"] = ["x": 1]
        let decoded = try DocumentCoding.decode(JSONSerialization.data(withJSONObject: dict))
        #expect(decoded.isReadOnly)
        #expect(decoded.newerSchemaVersion == WritingDocument.currentSchemaVersion + 1)
        #expect(decoded.document.blocks.count == 2)
    }

    @Test func newerSchemaThatCannotBeDecodedThrows() throws {
        let data = Data(#"{"schemaVersion": 99, "blocks": "something else"}"#.utf8)
        #expect(throws: DocumentCodingError.newerSchemaUnreadable(99)) {
            try DocumentCoding.decode(data)
        }
    }

    @Test func missingSchemaVersionThrows() {
        #expect(throws: DocumentCodingError.missingSchemaVersion) {
            try DocumentCoding.decode(Data(#"{"blocks": []}"#.utf8))
        }
    }

    @Test func olderSchemaWithoutMigrationThrows() {
        #expect(throws: DocumentCodingError.noMigration(from: 0)) {
            try DocumentCoding.decode(Data(#"{"schemaVersion": 0}"#.utf8))
        }
    }

    @Test func settingsDecodeWithMissingKeys() throws {
        let settings = try JSONDecoder().decode(DocumentSettings.self, from: Data("{}".utf8))
        #expect(settings == DocumentSettings())
    }

    @Test func packageRoundTripKeepsExtraFiles() throws {
        let doc = sampleDocument()
        let assets = FileWrapper(directoryWithFileWrappers: [:])
        assets.preferredFilename = "assets"
        let previous = FileWrapper(directoryWithFileWrappers: ["assets": assets])

        let wrapper = try DocumentPackage.makeFileWrapper(doc, previous: previous)
        #expect(wrapper.isDirectory)
        #expect(wrapper.fileWrappers?.keys.sorted() == ["assets", "document.json"])
        #expect(try DocumentPackage.read(wrapper).document == doc)
    }

    @Test func packageOnDiskRoundTrip() throws {
        let doc = sampleDocument()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(DocumentPackage.fileExtension)
        defer { try? FileManager.default.removeItem(at: url) }
        try DocumentPackage.makeFileWrapper(doc).write(to: url, options: .atomic, originalContentsURL: nil)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent("document.json").path))
        let reread = try DocumentPackage.read(FileWrapper(url: url))
        #expect(reread.document == doc)
    }

    @Test func packageWithoutJSONThrows() {
        #expect(throws: DocumentCodingError.missingDocumentJSON) {
            try DocumentPackage.read(FileWrapper(directoryWithFileWrappers: [:]))
        }
    }
}
