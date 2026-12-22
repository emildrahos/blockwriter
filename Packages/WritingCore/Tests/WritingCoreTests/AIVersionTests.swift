import Foundation
import Testing
@testable import WritingCore

@Suite("AI versions")
struct AIVersionTests {
    let clock = ManualClock()

    func document() -> WritingDocument {
        WritingDocument.imported(text: "## Kapitola\n\nPrilis zlutoucky kun\n\nupel dabelske ody", clock: clock)
    }

    func request(_ doc: WritingDocument, _ index: Int, _ text: String) -> AIVersionRequest {
        let block = doc.blocks[index]
        return AIVersionRequest(block: doc.shortID(block.id), rev: block.currentVersion.revision, text: text)
    }

    @Test func addsAMarkedVersionAndKeepsTheOriginal() throws {
        var doc = document()
        let before = doc
        let request = request(doc, 1, "Příliš žluťoučký kůň\n")
        let outcomes = doc.addAIVersions([request], onlyDiacritics: true, clock: clock)
        let block = doc.blocks[1]
        #expect(outcomes == [.added(blockID: block.id, version: 2, rev: block.currentVersion.revision)])
        #expect(block.currentVersion.text == "Příliš žluťoučký kůň" && block.currentVersion.isAI)
        #expect(block.versions[0] == before.blocks[1].versions[0] && !block.versions[0].isAI)
        #expect(block.referenceVersion?.number == 1)
        #expect(doc.blocks[2] == before.blocks[2])
    }

    @Test func doesNotCountAsWriting() {
        var doc = document()
        let before = doc
        clock.advance(by: 60)
        let request = request(doc, 1, "Příliš žluťoučký kůň")
        _ = doc.addAIVersions([request], onlyDiacritics: true, clock: clock)
        #expect(doc.activeWritingSeconds == before.activeWritingSeconds && doc.dailyLog == before.dailyLog)
        #expect(doc.lastEditedAt == before.lastEditedAt)
        #expect(DocumentStatistics(doc).writtenInTotal == DocumentStatistics(before).writtenInTotal)
        #expect(DocumentStatistics(doc).versionCount == 3)
    }

    /// The text changed after the AI read it: the user's edit wins.
    @Test func refusesTextThatChangedMeanwhile() {
        var doc = document()
        let stale = request(doc, 1, "Příliš žluťoučký kůň"), fine = request(doc, 2, "úpěl ďábelské ódy")
        doc.setCurrentText("Prilis zlutoucky kun bezel", blockID: doc.blocks[1].id, clock: clock)
        let outcomes = doc.addAIVersions([stale, fine, fine], onlyDiacritics: false, clock: clock)
        #expect(outcomes[0] == .changedSinceRead)
        #expect(outcomes[1] == .added(blockID: doc.blocks[2].id, version: 2, rev: doc.blocks[2].currentVersion.revision))
        #expect(outcomes[2] == .changedSinceRead)                 // the same block twice
        #expect(doc.blocks[1].versions.count == 1)
    }

    @Test func refusesWhatMakesNoSense() {
        var doc = document()
        let before = doc
        let requests = [request(doc, 0, "\nKapitola "), request(doc, 0, "\n"), request(doc, 1, " \n"), request(doc, 1, "Prilis zlutoucky kun"),
                        AIVersionRequest(block: "nope", rev: "", text: "x")]
        #expect(doc.addAIVersions(requests, onlyDiacritics: false, clock: clock) == [.sameText, .empty, .empty, .sameText, .unknownBlock])
        #expect(doc == before)
    }

    @Test func chapterTitlesGetVersionsOnOneLine() {
        var doc = document()
        let request = request(doc, 0, "Jiná\nkapitola\n")
        let outcomes = doc.addAIVersions([request], onlyDiacritics: false, clock: clock)
        let title = doc.blocks[0]
        #expect(outcomes == [.added(blockID: title.id, version: 2, rev: title.currentVersion.revision)])
        #expect(title.isChapter && title.currentVersion.text == "Jiná kapitola" && title.currentVersion.isAI)
        #expect(doc.finalCopyMarkdown.hasPrefix("## Jiná kapitola\n"))
    }

    @Test func onlyDiacriticsMeansOnlyDiacritics() {
        var doc = document()
        let changed = request(doc, 1, "Příliš žlutý kůň"), longer = request(doc, 2, "úpěl ďábelské ódy znovu")
        #expect(doc.addAIVersions([changed, longer], onlyDiacritics: true, clock: clock)
                == [.notOnlyDiacritics(was: "zlutoucky", became: "žlutý"), .notOnlyDiacritics(was: nil, became: nil)])
        #expect(WritingDocument.changeBeyondDiacritics(from: "**Rekl** „ano“, ze jo.", to: "**Řekl** „ano“, že jo.") == nil)
        #expect(WritingDocument.changeBeyondDiacritics(from: "rekl", to: "Řekl") != nil)       // capitals count
        #expect(WritingDocument.changeBeyondDiacritics(from: "a  b", to: "a b") != nil)        // so does spacing
    }

    @Test func theMarkIsSavedAndOldFilesReadFine() throws {
        var doc = document()
        let request = request(doc, 1, "Příliš žluťoučký kůň")
        _ = doc.addAIVersions([request], onlyDiacritics: false, clock: clock)
        let data = try DocumentCoding.encode(doc)
        #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "\"author\"").count == 2)   // only on the AI version
        #expect(try DocumentCoding.decode(data).document.blocks[1].currentVersion.isAI)
        #expect(try doc.reading().contains("versions=\"2\" author=\"ai\">"))
    }

    @Test func revisionIsStable() {
        let version = Version(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, number: 1, text: "kůň",
                              creation: .blank, createdAt: Date(timeIntervalSince1970: 0))
        var other = version
        other.text = "kun"
        #expect(version.revision.count == 8 && version.revision == version.revision && other.revision != version.revision)
    }
}
