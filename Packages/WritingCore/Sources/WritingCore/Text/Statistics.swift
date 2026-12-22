import Foundation

/// Word and character counts of one piece of text, Markdown markers excluded (SPEC §5.11).
public struct TextCounts: Sendable, Equatable {
    public var words: Int
    /// Characters including spaces (line breaks are not counted).
    public var characters: Int
    /// Characters without any whitespace.
    public var charactersWithoutSpaces: Int

    public static let zero = TextCounts(words: 0, characters: 0, charactersWithoutSpaces: 0)

    public static func + (a: TextCounts, b: TextCounts) -> TextCounts {
        TextCounts(words: a.words + b.words, characters: a.characters + b.characters,
                   charactersWithoutSpaces: a.charactersWithoutSpaces + b.charactersWithoutSpaces)
    }
}

extension TextStats {
    /// Counts in one pass over the marker-free text. Characters are grapheme clusters,
    /// so "č" or an emoji counts as one.
    public static func counts(_ text: String) -> TextCounts {
        let plain = MarkdownScanner.stripMarkers(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var words = 0
        plain.enumerateSubstrings(in: plain.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            words += 1
        }
        var characters = 0
        var nonSpace = 0
        for ch in plain where !ch.isNewline {
            characters += 1
            if !ch.isWhitespace { nonSpace += 1 }
        }
        return TextCounts(words: words, characters: characters, charactersWithoutSpaces: nonSpace)
    }
}

/// One piece of the final copy: a block's text or a chapter title.
public struct FinalCopyItem: Sendable, Equatable {
    public var text: String
    public var isChapter: Bool

    public init(_ text: String, isChapter: Bool = false) {
        self.text = text
        self.isChapter = isChapter
    }
}

extension WritingDocument {
    /// The final copy (SPEC §2, §11): current versions of active blocks and chapter titles,
    /// each trimmed of surrounding whitespace, empty ones skipped.
    public var finalCopyItems: [FinalCopyItem] {
        blocks.map { block in
            block.isChapter ? FinalCopyItem(block.chapterTitle, isChapter: true)
                : FinalCopyItem(block.currentVersion.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .filter { !$0.text.isEmpty }
    }

    /// The final copy as Markdown: blocks separated by one blank line, chapters as `## Title`.
    public var finalCopyMarkdown: String {
        finalCopyItems.map { $0.isChapter ? "## " + $0.text : $0.text }.joined(separator: "\n\n")
    }

    /// Every version of every block: active, parked and trashed.
    public var allVersions: [Version] {
        blocks.flatMap(\.versions) + parked.flatMap(\.versions) + trash.flatMap(\.block.versions)
    }
}

/// Statistics shown in the footer and inspector (SPEC §5.11). Counting goes through
/// `count`, so callers can cache per-text results (300 blocks recounted on every
/// keystroke would be too slow).
public struct DocumentStatistics: Sendable, Equatable {
    /// Non-empty blocks in the final copy, chapter titles not included.
    public var blocks: Int
    /// Chapters with a title.
    public var chapters: Int
    /// Counts of the final copy, chapter titles included.
    public var finalCopy: TextCounts
    /// Words summed over all versions of all blocks, trash included, AI versions not (SPEC §11).
    public var writtenInTotal: Int
    /// Versions of text blocks; like `blocks`, without chapter titles.
    public var versionCount: Int
    public var started: Date?
    public var lastEdit: Date?
    public var writingSeconds: Double

    public init(_ document: WritingDocument, count: (Version) -> TextCounts = { TextStats.counts($0.text) }) {
        var final = TextCounts.zero
        var nonEmpty = 0
        var titled = 0
        for block in document.blocks {
            let version = block.currentVersion
            guard !version.text.allSatisfy(\.isWhitespace) else { continue }
            if block.isChapter { titled += 1 } else { nonEmpty += 1 }
            final = final + count(version)
        }
        blocks = nonEmpty
        chapters = titled
        finalCopy = final
        let versions = document.allVersions
        writtenInTotal = versions.reduce(0) { $1.isAI ? $0 : $0 + count($1).words }
        let titles = (document.blocks + document.trash.map(\.block)).filter(\.isChapter)
        versionCount = versions.count - titles.reduce(0) { $0 + $1.versions.count }
        started = document.firstEditedAt
        lastEdit = document.lastEditedAt
        writingSeconds = document.activeWritingSeconds
    }

    /// Elapsed time since `started`, in whole days (0 on the first day).
    public func elapsedDays(now: Date, timeZone: TimeZone = .current) -> Int? {
        guard let started else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let from = calendar.startOfDay(for: started)
        let to = calendar.startOfDay(for: now)
        return max(0, calendar.dateComponents([.day], from: from, to: to).day ?? 0)
    }
}
