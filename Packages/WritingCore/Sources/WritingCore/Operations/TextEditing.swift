import Foundation

/// Active writing time (SPEC §5.10): the gap since the previous edit counts if it
/// is at most the idle threshold; otherwise a new session starts and nothing is added.
public enum ActiveTime {
    public static let idleThreshold: TimeInterval = 300

    /// The previous edit is the document's `lastEditedAt` (any content or
    /// structural change, SPEC §11).
    public static func countedGap(since previous: Date?, now: Date) -> TimeInterval {
        guard let previous else { return 0 }
        let gap = now.timeIntervalSince(previous)
        return (gap > 0 && gap <= idleThreshold) ? gap : 0
    }
}

extension DayLog {
    /// `yyyy-MM-dd` of the local calendar day.
    public static func key(for date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

extension Version {
    /// Records a text change at `date`.
    mutating func markEdited(at date: Date) {
        if firstEditedAt == nil { firstEditedAt = date }
        lastEditedAt = date
    }
}

extension WritingDocument {
    /// Replaces the text of the block's current version (a typed edit).
    /// Updates the version's and the document's edit timestamps and the active
    /// writing time and daily log (SPEC §5.10, §11).
    /// Returns `false` if the block does not exist or the text is unchanged.
    @discardableResult
    public mutating func setCurrentText(_ text: String, blockID: UUID, clock: any WallClock,
                                        timeZone: TimeZone = .current) -> Bool {
        guard let old = block(id: blockID)?.currentVersion.text, old != text else { return false }
        let now = clock.now()
        let gap = ActiveTime.countedGap(since: lastEditedAt, now: now)
        updateBlock(id: blockID) { block in
            block.currentVersion.text = text
            block.currentVersion.markEdited(at: now)
            block.currentVersion.activeWritingSeconds += gap
        }
        activeWritingSeconds += gap
        let added = max(0, TextStats.wordCount(text) - TextStats.wordCount(old))
        logDay(at: now, timeZone: timeZone, seconds: gap, wordsAdded: added)
        markEdited(at: now)
        return true
    }

    /// Adds to the `DayLog` of the local calendar day of `date` (created on demand, kept sorted).
    mutating func logDay(at date: Date, timeZone: TimeZone, seconds: Double, wordsAdded: Int) {
        guard seconds > 0 || wordsAdded > 0 else { return }
        let day = DayLog.key(for: date, timeZone: timeZone)
        if let i = dailyLog.lastIndex(where: { $0.day == day }) {
            dailyLog[i].seconds += seconds
            dailyLog[i].wordsAdded += wordsAdded
        } else {
            dailyLog.append(DayLog(day: day, seconds: seconds, wordsAdded: wordsAdded))
            dailyLog.sort { $0.day < $1.day }
        }
    }

    /// Restores a version's text without counting it as writing (used by undo).
    public mutating func restoreText(_ text: String, blockID: UUID, versionID: UUID) {
        updateBlock(id: blockID) { block in
            guard let i = block.versions.firstIndex(where: { $0.id == versionID }) else { return }
            block.versions[i].text = text
        }
    }
}
