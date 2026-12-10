import Foundation
import Testing
@testable import WritingCore

@Suite("Text editing & new documents")
struct TextEditingTests {
    @Test func newDocumentHasOnePristineBlock() {
        let clock = ManualClock()
        let doc = WritingDocument.new(clock: clock)
        #expect(doc.schemaVersion == WritingDocument.currentSchemaVersion)
        #expect(doc.blocks.count == 1)
        #expect(doc.blocks[0].versions.count == 1)
        #expect(doc.blocks[0].currentVersion.number == 1)
        #expect(doc.blocks[0].currentVersion.isPristineEmpty)
        #expect(doc.createdAt == clock.now())
        #expect(doc.firstEditedAt == nil && doc.lastEditedAt == nil)
    }

    @Test func typingSetsVersionAndDocumentTimestamps() {
        let clock = ManualClock()
        var doc = WritingDocument.new(clock: clock)
        let id = doc.blocks[0].id
        let start = clock.now()

        clock.advance(by: 5)
        let changedA = doc.setCurrentText("A", blockID: id, clock: clock)
        #expect(changedA)
        let first = clock.now()
        clock.advance(by: 5)
        let changedB = doc.setCurrentText("Ab", blockID: id, clock: clock)
        #expect(changedB)
        let last = clock.now()

        let v = doc.blocks[0].currentVersion
        #expect(v.text == "Ab")
        #expect(v.createdAt == start)
        #expect(v.firstEditedAt == first)
        #expect(v.lastEditedAt == last)
        #expect(!v.isPristineEmpty)
        #expect(doc.firstEditedAt == first)
        #expect(doc.lastEditedAt == last)
        #expect(doc.blocks[0].firstEditedAt == first)
        #expect(doc.blocks[0].lastEditedAt == last)
    }

    @Test func unchangedTextIsNotAnEdit() {
        let clock = ManualClock()
        var doc = WritingDocument.new(clock: clock)
        let same = doc.setCurrentText("", blockID: doc.blocks[0].id, clock: clock)
        #expect(!same)
        #expect(doc.lastEditedAt == nil)
        let missing = doc.setCurrentText("x", blockID: UUID(), clock: clock)
        #expect(!missing)
    }

    @Test func clearedVersionIsNotPristine() {
        let clock = ManualClock()
        var doc = WritingDocument.new(clock: clock)
        let id = doc.blocks[0].id
        doc.setCurrentText("typed", blockID: id, clock: clock)
        doc.setCurrentText("", blockID: id, clock: clock)
        #expect(!doc.blocks[0].currentVersion.isPristineEmpty)
    }

    @Test func editingParkedBlock() {
        let clock = ManualClock()
        var doc = WritingDocument.new(clock: clock)
        doc.parked = [Block.empty(at: clock.now())]
        let id = doc.parked[0].id
        #expect(doc.location(of: id) == BlockLocation(list: .parked, index: 0))
        let changed = doc.setCurrentText("idea", blockID: id, clock: clock)
        #expect(changed)
        #expect(doc.parked[0].currentVersion.text == "idea")
    }

    @Test func restoreTextDoesNotTouchTimestamps() {
        let clock = ManualClock()
        var doc = WritingDocument.new(clock: clock)
        let block = doc.blocks[0]
        doc.setCurrentText("hello", blockID: block.id, clock: clock)
        let before = doc.blocks[0].currentVersion.lastEditedAt
        clock.advance(by: 60)
        doc.restoreText("", blockID: block.id, versionID: block.currentVersionID)
        #expect(doc.blocks[0].currentVersion.text == "")
        #expect(doc.blocks[0].currentVersion.lastEditedAt == before)
    }
}
