import Foundation
import Testing
@testable import WritingCore

@Suite("Versions")
struct VersionTests {
    let clock = ManualClock()

    private func doc(_ text: String = "Draft one.") -> (WritingDocument, UUID) {
        let d = makeDocument([text], clock: clock)
        return (d, d.blocks[0].id)
    }

    @Test func newBlankVersionIsEmptyBasedOnCurrentAndCurrent() throws {
        var (d, id) = doc()
        let v1 = d.blocks[0].currentVersion
        clock.advance(by: 30)
        let newRaw = d.newVersion(blockID: id, creation: .blank, clock: clock)
        let new = try #require(newRaw)
        let block = d.blocks[0]
        #expect(block.versions.count == 2)
        #expect(block.currentVersionID == new)
        let v2 = block.currentVersion
        #expect(v2.number == 2 && v2.text.isEmpty && v2.creation == .blank)
        #expect(v2.basedOnVersionID == v1.id)
        #expect(v2.createdAt == clock.now())
        #expect(v2.firstEditedAt == nil && v2.lastEditedAt == nil)
        #expect(block.versions[0] == v1)                       // v1 untouched
        #expect(block.referenceVersion?.id == v1.id)
        #expect(d.lastEditedAt == clock.now())
    }

    @Test func duplicateCopiesTextWithoutCountingAsEdit() throws {
        var (d, id) = doc("Keep **this**.")
        let newRaw = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = try #require(newRaw)
        let v2 = d.blocks[0].currentVersion
        #expect(v2.text == "Keep **this**.")
        #expect(v2.creation == .duplicate)
        #expect(v2.firstEditedAt == nil)
        #expect(!v2.isPristineEmpty)
    }

    @Test func newVersionOfPristineEmptyVersionDoesNothing() {
        var d = WritingDocument.new(clock: clock)
        let id = d.blocks[0].id
        let before = d
        let r1 = d.newVersion(blockID: id, creation: .blank, clock: clock)
        let r2 = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        #expect(r1 == nil && r2 == nil)
        #expect(d == before)
    }

    @Test func branchingFromAnOlderVersion() throws {
        var (d, id) = doc()
        let v1 = d.blocks[0].currentVersionID
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)          // v2 from v1
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)          // v3 from v2
        let switched = d.switchVersion(blockID: id, to: v1, clock: clock)
        #expect(switched)
        let v4Raw = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        let v4 = try #require(v4Raw)
        let block = d.blocks[0]
        #expect(block.versions.map(\.number) == [1, 2, 3, 4])
        #expect(block.version(id: v4)?.basedOnVersionID == v1)
        #expect(block.referenceVersion?.id == v1)
    }

    @Test func numbersAreMaxPlusOneAndNeverReusedForKeptVersions() {
        var (d, id) = doc()
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)   // v2
        _ = d.newVersion(blockID: id, creation: .blank, clock: clock)       // v3, pristine
        _ = d.switchVersion(blockID: id, by: -1, clock: clock)               // v3 discarded
        #expect(d.blocks[0].versions.map(\.number) == [1, 2])
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        #expect(d.blocks[0].versions.map(\.number) == [1, 2, 3])
    }

    @Test func newVersionClearsPinnedReference() {
        var (d, id) = doc()
        let v1 = d.blocks[0].currentVersionID
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        let pinned = d.pinReference(v1, blockID: id)
        #expect(pinned && d.blocks[0].referenceVersionID == v1)
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        #expect(d.blocks[0].referenceVersionID == nil)
    }
}

@Suite("Version switching")
struct VersionSwitchingTests {
    let clock = ManualClock()

    @Test func switchingChangesCurrentButNoVersionTimestamps() throws {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        let versionsBefore = d.blocks[0].versions
        clock.advance(by: 100)
        let r = d.switchVersion(blockID: id, by: -1, clock: clock)
        #expect(r)
        #expect(d.blocks[0].currentVersion.number == 1)
        #expect(d.blocks[0].versions == versionsBefore)
        #expect(d.lastEditedAt == clock.now())
    }

    @Test func stepStopsAtEnds() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        let next = d.switchVersion(blockID: id, by: 1, clock: clock)
        #expect(!next)
        _ = d.switchVersion(blockID: id, by: -1, clock: clock)
        let prev = d.switchVersion(blockID: id, by: -1, clock: clock)
        #expect(!prev)
        #expect(d.blocks[0].currentVersion.number == 1)
    }

    @Test func switchingToCurrentIsNoChange() {
        var d = makeDocument(["One"], clock: clock)
        let block = d.blocks[0]
        let r = d.switchVersion(blockID: block.id, to: block.currentVersionID, clock: clock)
        #expect(!r)
    }

    @Test func editingAnOlderVersionAfterSwitching() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = d.switchVersion(blockID: id, by: -1, clock: clock)
        clock.advance(by: 10)
        d.setCurrentText("One, revised", blockID: id, clock: clock)
        let v1 = d.blocks[0].versions[0]
        #expect(v1.text == "One, revised" && v1.lastEditedAt == clock.now())
        #expect(d.blocks[0].versions[1].text == "One")
    }
}

@Suite("Empty-version rule")
struct EmptyVersionRuleTests {
    let clock = ManualClock()

    @Test func pristineVersionIsDiscardedWhenSwitchingAway() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        let v1 = d.blocks[0].currentVersionID
        _ = d.newVersion(blockID: id, creation: .blank, clock: clock)
        _ = d.switchVersion(blockID: id, to: v1, clock: clock)
        #expect(d.blocks[0].versions.count == 1)
        #expect(d.blocks[0].currentVersionID == v1)
    }

    @Test func clearedVersionWithHistoryIsKept() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .blank, clock: clock)
        d.setCurrentText("typed", blockID: id, clock: clock)
        d.setCurrentText("", blockID: id, clock: clock)
        _ = d.switchVersion(blockID: id, by: -1, clock: clock)
        #expect(d.blocks[0].versions.count == 2)
    }

    @Test func duplicateWithTextIsKept() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = d.switchVersion(blockID: id, by: -1, clock: clock)
        #expect(d.blocks[0].versions.count == 2)
    }

    @Test func discardRepairsLineageAndPinnedReference() throws {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        let v1 = d.blocks[0].currentVersionID
        let v2Raw = d.newVersion(blockID: id, creation: .blank, clock: clock)   // pristine
        let v2 = try #require(v2Raw)
        // Simulate a version based on the pristine one (e.g. from an older file).
        var v3 = Version(number: 3, text: "Three", basedOnVersionID: v2, creation: .blank, createdAt: clock.now())
        v3.firstEditedAt = clock.now()
        d.blocks[0].versions.append(v3)
        d.blocks[0].referenceVersionID = v2
        _ = d.switchVersion(blockID: id, to: v3.id, clock: clock)
        let block = d.blocks[0]
        #expect(block.versions.map(\.number) == [1, 3])
        #expect(block.version(id: v3.id)?.basedOnVersionID == v1)
        #expect(block.referenceVersionID == nil)
    }

    @Test func saveDropsPristineVersionsAndFallsBackToBasedOn() {
        var d = makeDocument(["One", "Two"], clock: clock)
        let a = d.blocks[0].id
        _ = d.newVersion(blockID: a, creation: .duplicate, clock: clock)   // v2 "One"
        _ = d.switchVersion(blockID: a, by: -1, clock: clock)               // back on v1
        _ = d.newVersion(blockID: a, creation: .blank, clock: clock)       // v3 based on v1, pristine
        let saved = d.prunedForSaving()
        #expect(saved.blocks[0].versions.map(\.number) == [1, 2])
        #expect(saved.blocks[0].currentVersion.number == 1)
        #expect(d.blocks[0].versions.count == 3)                            // in memory untouched
    }

    @Test func saveFallsBackToHighestNumberWithoutBasedOn() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)  // v2
        var pristine = Version(number: 3, text: "", creation: .blank, createdAt: clock.now())
        pristine.basedOnVersionID = nil
        d.blocks[0].versions.append(pristine)
        d.blocks[0].currentVersionID = pristine.id
        let saved = d.prunedForSaving()
        #expect(saved.blocks[0].currentVersion.number == 2)
    }

    @Test func savePrunesParkedAndTrashedBlocksToo() {
        var d = makeDocument(["One", "Two"], clock: clock)
        let id = d.blocks[1].id
        _ = d.newVersion(blockID: id, creation: .blank, clock: clock)
        _ = d.moveToTrash(blockID: id, clock: clock)
        let saved = d.prunedForSaving()
        #expect(saved.trash[0].block.versions.count == 1)
        #expect(saved.trash[0].block.currentVersion.text == "Two")
    }
}

@Suite("References")
struct ReferenceTests {
    let clock = ManualClock()

    @Test func automaticReferenceIsBasedOnElsePreviousElseNext() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        let v1 = d.blocks[0].currentVersionID
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)   // v2 ← v1
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)   // v3 ← v2
        #expect(d.blocks[0].referenceVersion?.number == 2)
        // v3 without lineage: previous number.
        d.blocks[0].versions[2].basedOnVersionID = nil
        #expect(d.blocks[0].referenceVersion?.number == 2)
        // v1 has no basedOn and no lower number: next higher.
        _ = d.switchVersion(blockID: id, to: v1, clock: clock)
        #expect(d.blocks[0].referenceVersion?.number == 2)
    }

    @Test func pinnedReferenceWinsUnlessItIsCurrent() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        let v1 = d.blocks[0].currentVersionID
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        _ = d.pinReference(v1, blockID: id)
        #expect(d.blocks[0].referenceVersion?.id == v1)
        _ = d.switchVersion(blockID: id, to: v1, clock: clock)
        #expect(d.blocks[0].referenceVersion?.number == 2)   // pinned == current → automatic
        let pinCurrent = d.pinReference(v1, blockID: id)     // pinning current = automatic
        #expect(pinCurrent && d.blocks[0].referenceVersionID == nil)
        let again = d.pinReference(nil, blockID: id)
        #expect(!again)
    }

    @Test func visibilityRules() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        #expect(!d.blocks[0].showsReference(hideAll: false))  // single version
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        #expect(d.blocks[0].showsReference(hideAll: false))
        #expect(!d.blocks[0].showsReference(hideAll: true))   // global hide overrides
        let off = d.setShowsReference(false, blockID: id)
        #expect(off && !d.blocks[0].showsReference(hideAll: false))
        let hide = d.setHideAllReferences(true)
        #expect(hide && d.settings.hideAllReferences)
    }

    @Test func referenceTogglesAreNotEdits() {
        var d = makeDocument(["One"], clock: clock)
        let id = d.blocks[0].id
        _ = d.newVersion(blockID: id, creation: .duplicate, clock: clock)
        let edited = d.lastEditedAt
        clock.advance(by: 100)
        _ = d.setShowsReference(false, blockID: id)
        _ = d.pinReference(d.blocks[0].versions[0].id, blockID: id)
        _ = d.setHideAllReferences(true)
        #expect(d.lastEditedAt == edited)
        #expect(d.blocks[0].versions.allSatisfy { $0.lastEditedAt == nil || $0.lastEditedAt! <= edited! })
    }
}

@Suite("Word count")
struct WordCountTests {
    @Test func englishCzechAndMarkers() {
        #expect(TextStats.wordCount("") == 0)
        #expect(TextStats.wordCount("The **quick** brown fox.") == 4)
        #expect(TextStats.wordCount("Příliš žluťoučký kůň úpěl ďábelské ódy.") == 6)
        #expect(TextStats.wordCount("snake_case and *it*") == 3)
    }
}
