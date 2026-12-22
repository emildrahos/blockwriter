import Foundation
import Testing
@testable import WritingCore

private let prague = TimeZone(identifier: "Europe/Prague")!

@Suite("Active writing time")
struct ActiveTimeTests {
    @Test func gapsUpToThresholdCountForDocumentVersionAndDay() {
        let clock = ManualClock()     // 2027-01-15 08:00 UTC = 09:00 Prague
        var doc = WritingDocument.new(clock: clock)
        let id = doc.blocks[0].id
        doc.setCurrentText("One", blockID: id, clock: clock, timeZone: prague)    // first edit: no previous → 0
        #expect(doc.activeWritingSeconds == 0)
        clock.advance(by: 30)
        doc.setCurrentText("One two", blockID: id, clock: clock, timeZone: prague)
        clock.advance(by: 300)                                                   // exactly the threshold: counts
        doc.setCurrentText("One two three", blockID: id, clock: clock, timeZone: prague)
        #expect(doc.activeWritingSeconds == 330)
        #expect(doc.blocks[0].currentVersion.activeWritingSeconds == 330)
        clock.advance(by: 301)                                                   // idle: new session
        doc.setCurrentText("One two three four", blockID: id, clock: clock, timeZone: prague)
        #expect(doc.activeWritingSeconds == 330)
        #expect(doc.dailyLog == [DayLog(day: DayLog.key(for: clock.now(), timeZone: prague), seconds: 330, wordsAdded: 4)])
    }

    @Test func timeGoesToTheEditedVersionOnly() {
        let clock = ManualClock()
        var doc = makeDocument(["A"], clock: clock)
        let id = doc.blocks[0].id
        _ = doc.newVersion(blockID: id, creation: .blank, clock: clock)
        clock.advance(by: 10)
        doc.setCurrentText("B", blockID: id, clock: clock, timeZone: prague)
        #expect(doc.blocks[0].versions.map(\.activeWritingSeconds) == [0, 10])
    }

    @Test func structuralChangesAddNoTimeButResetTheGap() {
        let clock = ManualClock()
        var doc = makeDocument(["A", "B"], clock: clock)
        doc.lastEditedAt = clock.now()
        clock.advance(by: 200)
        _ = doc.moveBlock(blockID: doc.blocks[1].id, by: -1, clock: clock)
        _ = doc.split(blockID: doc.blocks[0].id, at: 0, clock: clock)
        _ = doc.mergeWithNext(blockID: doc.blocks[0].id, clock: clock)
        #expect(doc.activeWritingSeconds == 0)
        #expect(doc.dailyLog.isEmpty)
        clock.advance(by: 60)
        doc.setCurrentText("B!", blockID: doc.blocks[0].id, clock: clock, timeZone: prague)
        #expect(doc.activeWritingSeconds == 60)                 // gap since the last structural change
    }

    @Test func dayLogUsesTheLocalCalendarDay() {
        // 22:59:00 UTC on 15 Jan = 23:59 in Prague; two minutes later it is 16 Jan in Prague.
        let clock = ManualClock(Date(timeIntervalSince1970: 1_800_053_940))
        var doc = WritingDocument.new(clock: clock)
        let id = doc.blocks[0].id
        let firstDay = DayLog.key(for: clock.now(), timeZone: prague)
        doc.setCurrentText("Late", blockID: id, clock: clock, timeZone: prague)
        clock.advance(by: 120)
        let secondDay = DayLog.key(for: clock.now(), timeZone: prague)
        #expect(firstDay != secondDay)
        doc.setCurrentText("Late night", blockID: id, clock: clock, timeZone: prague)
        #expect(doc.dailyLog.map(\.day) == [firstDay, secondDay])
        #expect(doc.dailyLog.map(\.seconds) == [0, 120])
        #expect(doc.dailyLog.map(\.wordsAdded) == [1, 1])
    }

    @Test func wordsAddedNeverNegative() {
        let clock = ManualClock()
        var doc = makeDocument(["one two three"], clock: clock)
        let id = doc.blocks[0].id
        doc.setCurrentText("one", blockID: id, clock: clock, timeZone: prague)
        #expect(doc.dailyLog.isEmpty || doc.dailyLog[0].wordsAdded == 0)
    }

    @Test func dayKeyFormat() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
        #expect(DayLog.key(for: date, timeZone: TimeZone(identifier: "UTC")!) == "2027-01-15")
        #expect(DayLog.key(for: date, timeZone: TimeZone(identifier: "Pacific/Honolulu")!) == "2027-01-14")
    }
}

@Suite("Counting")
struct CountingTests {
    @Test func englishCounts() {
        let c = TextStats.counts("The **quick** brown fox.")
        #expect(c == TextCounts(words: 4, characters: 20, charactersWithoutSpaces: 17))
    }

    @Test func czechCounts() {
        let c = TextStats.counts("Příliš žluťoučký kůň úpěl ďábelské ódy.")
        #expect(c.words == 6)
        #expect(c.characters == 39)
        #expect(c.charactersWithoutSpaces == 34)
    }

    @Test func decomposedCzechCountsAsOneCharacterPerLetter() {
        let decomposed = "c\u{30C}" + "a"      // č written as c + combining caron
        #expect(TextStats.counts(decomposed).characters == 2)
    }

    @Test func markersAndLineBreaksAreNotCounted() {
        let c = TextStats.counts("*Jedna* _dvě_\n**tři**")
        #expect(c == TextCounts(words: 3, characters: 12, charactersWithoutSpaces: 11))
    }

    @Test func unmatchedMarkersAreCounted() {
        #expect(TextStats.counts("5 * 3").characters == 5)
        #expect(TextStats.counts("snake_case").words == 1)
    }

    @Test func hyphensApostrophesAndNumbers() {
        #expect(TextStats.counts("It's a well-known fact: 3.14 is pi.").words == 8)
    }
}

@Suite("Final copy & document statistics")
struct DocumentStatisticsTests {
    let clock = ManualClock()

    @Test func finalCopyTrimsAndSkipsEmptyBlocks() {
        let doc = makeDocument(["  First.\n", "", "   ", "Second *one*."], clock: clock)
        #expect(doc.finalCopyItems.map(\.text) == ["First.", "Second *one*."])
        #expect(doc.finalCopyMarkdown == "First.\n\nSecond *one*.")
    }

    @Test func statisticsCountOnlyCurrentVersionsOfActiveBlocks() {
        var doc = makeDocument(["One two", "Three", ""], clock: clock)
        let first = doc.blocks[0].id
        _ = doc.newVersion(blockID: first, creation: .duplicate, clock: clock)
        doc.setCurrentText("One two four five", blockID: first, clock: clock)
        doc.parked = [Block.withText("parked words here", at: clock.now(), origin: nil)]
        _ = doc.moveToTrash(blockID: doc.blocks[1].id, clock: clock)
        let stats = DocumentStatistics(doc)
        #expect(stats.blocks == 1)
        #expect(stats.finalCopy.words == 4)
        // All versions: "One two" (2) + "One two four five" (4) + "" (0) + parked (3) + trashed "Three" (1)
        #expect(stats.writtenInTotal == 10)
        #expect(stats.versionCount == 5)
    }

    @Test func countClosureIsUsedForEveryVersion() {
        let doc = makeDocument(["a", "b", "c"], clock: clock)
        var calls = 0
        _ = DocumentStatistics(doc) { version in
            calls += 1
            return TextStats.counts(version.text)
        }
        #expect(calls == 6)    // 3 final copy + 3 written in total (cacheable by the caller)
    }

    @Test func elapsedDaysByCalendarDay() {
        var doc = makeDocument(["x"], clock: clock)
        doc.firstEditedAt = clock.now()
        let stats = DocumentStatistics(doc)
        #expect(stats.elapsedDays(now: clock.now(), timeZone: prague) == 0)
        #expect(stats.elapsedDays(now: clock.now().addingTimeInterval(26 * 86_400), timeZone: prague) == 26)
        #expect(DocumentStatistics(WritingDocument.new(clock: clock)).elapsedDays(now: clock.now()) == nil)
    }
}
