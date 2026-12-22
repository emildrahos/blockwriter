import Foundation
import Testing
@testable import WritingCore

@Suite("Reviewing AI versions")
struct AIReviewTests {
    let clock = ManualClock()

    /// "Uvod" (title), "prvni", "druhy" with AI versions for all; "treti" without.
    func document() -> WritingDocument {
        var doc = WritingDocument.imported(text: "## Uvod\n\nprvni\n\ndruhy\n\ntreti", clock: clock)
        let requests = zip(doc.blocks, ["Úvod", "první", "druhý"]).map {
            AIVersionRequest(block: doc.shortID($0.id), rev: $0.currentVersion.revision, text: $1)
        }
        _ = doc.addAIVersions(requests, onlyDiacritics: true, clock: clock)
        return doc
    }

    @Test func keepingAndRejecting() {
        var doc = document()
        let ids = doc.blocks.map(\.id)
        #expect(doc.blocksToReview == Array(ids[0...2]))

        let edited = doc.lastEditedAt
        clock.advance(by: 60)
        let kept = doc.keepAIVersion(blockID: ids[0])
        #expect(kept && doc.lastEditedAt == edited)
        #expect(doc.blocks[0].currentVersion.text == "Úvod" && doc.blocks[0].currentVersion.isAI && !doc.blocks[0].currentVersion.needsReview)
        let twice = doc.keepAIVersion(blockID: ids[0]), rejectKept = doc.rejectAIVersion(blockID: ids[0], clock: clock)
        #expect(!twice && !rejectKept)

        let rejected = doc.rejectAIVersion(blockID: ids[1], clock: clock)
        #expect(rejected)
        #expect(doc.blocks[1].versions.map(\.text) == ["prvni"] && doc.blocks[1].currentVersion.number == 1)
        let own = doc.rejectAIVersion(blockID: ids[3], clock: clock)
        #expect(!own && doc.blocks[3].versions.count == 1)
        #expect(doc.blocksToReview == [ids[2]])
    }

    @Test func keepingAll() {
        var doc = document()
        let count = doc.keepAllAIVersions(), again = doc.keepAllAIVersions()
        #expect(count == 3 && again == 0 && doc.blocksToReview.isEmpty)
        #expect(doc.blocks.map(\.currentVersion.text) == ["Úvod", "první", "druhý", "treti"])
    }

    /// Going back to one's own version by hand is a decision too.
    @Test func versionsNotShownNeedNoReview() {
        var doc = document()
        let id = doc.blocks[1].id
        _ = doc.switchVersion(blockID: id, by: -1, clock: clock)
        #expect(!doc.blocksToReview.contains(id) && doc.blocks[1].versions.count == 2)
    }

    /// A second AI version on top of an unchecked one: rejecting goes back one step at a time.
    @Test func rejectingOneOfTwo() {
        var doc = document()
        let block = doc.blocks[1]
        _ = doc.addAIVersions([AIVersionRequest(block: doc.shortID(block.id), rev: block.currentVersion.revision, text: "úplně první")],
                              onlyDiacritics: false, clock: clock)
        let first = doc.rejectAIVersion(blockID: block.id, clock: clock)
        #expect(first && doc.blocks[1].currentVersion.text == "první")
        #expect(doc.blocksToReview.contains(block.id))
        let second = doc.rejectAIVersion(blockID: block.id, clock: clock)
        #expect(second && doc.blocks[1].currentVersion.text == "prvni")
    }

    @Test func versionsMadeFromARejectedOneKeepALineage() {
        var doc = document()
        let id = doc.blocks[1].id, ai = doc.blocks[1].currentVersionID, original = doc.blocks[1].versions[0].id
        _ = doc.newVersion(blockID: id, creation: .duplicate, clock: clock)
        #expect(!doc.blocksToReview.contains(id))                       // the copy is the user's
        _ = doc.switchVersion(blockID: id, to: ai, clock: clock)
        let rejected = doc.rejectAIVersion(blockID: id, clock: clock)
        #expect(rejected && doc.blocks[1].versions.map(\.basedOnVersionID) == [nil, original])
    }

    @Test func theDocumentRemembersWhatWasChecked() throws {
        var doc = document()
        _ = doc.keepAIVersion(blockID: doc.blocks[0].id)
        let data = try DocumentCoding.encode(doc)
        #expect(try DocumentCoding.decode(data).document.blocksToReview == Array(doc.blocks[1...2].map(\.id)))
        #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "isReviewed").count == 2)
    }
}

@Suite("Text differences")
struct TextDiffTests {
    func changed(_ old: String, _ new: String) -> ([String], [String]) {
        let diff = TextDiff.words(from: old, to: new)
        return (diff.old.map { (old as NSString).substring(with: $0) }, diff.new.map { (new as NSString).substring(with: $0) })
    }

    @Test func accents() {
        #expect(changed("Rekl, ze prijde.", "Řekl, že přijde.") == (["Rekl", "ze prijde"], ["Řekl", "že přijde"]))
        #expect(changed("Uvod", "Úvod") == (["Uvod"], ["Úvod"]))
        // Most words may change when it is only accents.
        #expect(changed("prilis zlutoucky kun upel dabelske ody a ja", "příliš žluťoučký kůň úpěl ďábelské ódy a já").1 == ["příliš žluťoučký kůň úpěl ďábelské ódy", "já"])
    }

    @Test func wordsAndPunctuation() {
        #expect(changed("The cat sat on the mat today.", "The black cat sat on a mat, today.") == (["the"], ["black", "a", ","]))
        #expect(changed("one two three", "one three") == (["two"], []))
        #expect(changed("a **bold** 🐎 word", "a **brave** 🐎 word") == (["bold"], ["brave"]))
        #expect(changed("same", "same") == ([], []))
        #expect(changed("a  b", "a b").0 == [" "])                      // only the spacing
    }

    @Test func anotherTextIsNotMarked() {
        let czech = "Ráno vyšli na cestu a dlouho nikdo nic neřekl, protože pršelo."
        let english = "In the morning they set out, and for a long time nobody spoke, because of the rain."
        #expect(changed(czech, english) == ([], []))
    }

    @Test func longTextsAreFast() {
        let words = (0..<20_000).map { "slovo\($0 % 997)" }
        var other = words
        other[10_000] = "jine"
        let old = words.joined(separator: " ")
        let clock = ContinuousClock()
        let time = clock.measure {
            #expect(TextDiff.words(from: old, to: other.joined(separator: " ")).new.count == 1)
            #expect(TextDiff.words(from: old, to: words.reversed().joined(separator: " ")) == TextDiff(old: [], new: []))
            let short = words.prefix(1400).joined(separator: " ")
            _ = TextDiff.words(from: short, to: words.prefix(1400).shuffled().joined(separator: " "))
        }
        #expect(time < .seconds(5), "\(time)")
        print("DIFFTIME", time)
    }
}
