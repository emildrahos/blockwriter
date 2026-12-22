import Foundation

// Chapters (SPEC §11). A chapter heading is a block with `kind == .chapter` in the active
// list; its chapter is every block below it up to the next heading. Blocks above the first
// heading belong to no chapter. Headings have versions like any block, but are never parked,
// merged or duplicated.

extension Block {
    public var isChapter: Bool { kind == .chapter }

    /// The heading's title on one line, trimmed (Markdown markers kept).
    public var chapterTitle: String { Self.titleLine(currentVersion.text) }

    static func titleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// A heading whose title counts as written now; an empty title is a pristine heading.
    static func chapter(title: String, at date: Date, origin: BlockOrigin? = nil) -> Block {
        var block = title.isEmpty ? Block.empty(at: date, origin: origin)
            : Block.withText(title, at: date, origin: origin)
        block.kind = .chapter
        return block
    }
}

extension WritingDocument {
    /// Whether the file needs schema 2.
    var usesChapters: Bool {
        blocks.contains(where: \.isChapter) || parked.contains(where: \.isChapter)
            || trash.contains(where: \.block.isChapter)
    }

    /// Indices in `blocks` of the heading and everything in its chapter.
    public func chapterRange(headingID: UUID) -> Range<Int>? {
        guard let start = blocks.firstIndex(where: { $0.id == headingID }), blocks[start].isChapter else { return nil }
        let end = blocks[(start + 1)...].firstIndex(where: \.isChapter) ?? blocks.count
        return start..<end
    }

    /// The heading of the chapter that the active block at `index` is in (itself for a heading).
    public func chapterHeading(at index: Int) -> Block? {
        guard blocks.indices.contains(index) else { return nil }
        return blocks[...index].last(where: \.isChapter)
    }

    /// Inserts an empty heading at `index` (clamped) in the active list. Like any empty block
    /// it disappears again if it is left without a title.
    @discardableResult
    public mutating func insertChapter(at index: Int, clock: any WallClock) -> UUID {
        let now = clock.now()
        let heading = Block.chapter(title: "", at: now)
        blocks.insert(heading, at: min(max(index, 0), blocks.count))
        markEdited(at: now)
        return heading.id
    }

    /// Where a dragged chapter can land: the start of a chapter or the end of the document,
    /// whichever is closest to `index`. Anywhere else it would swallow another chapter's blocks.
    public func chapterBoundary(nearest index: Int) -> Int {
        let starts = blocks.indices.filter { blocks[$0].isChapter }
        return (starts + [blocks.count]).min { abs($0 - index) < abs($1 - index) } ?? blocks.count
    }

    /// Moves a whole chapter to the chapter boundary nearest to `destination`.
    mutating func moveChapter(headingID: UUID, toOffset destination: Int, clock: any WallClock) -> Bool {
        guard let range = chapterRange(headingID: headingID) else { return false }
        let target = chapterBoundary(nearest: destination)
        guard target < range.lowerBound || target > range.upperBound else { return false }
        let chapter = Array(blocks[range])
        blocks.removeSubrange(range)
        blocks.insert(contentsOf: chapter, at: target < range.lowerBound ? target : target - chapter.count)
        markEdited(at: clock.now())
        return true
    }

    /// Swaps a whole chapter with the chapter above (`-1`) or below (`+1`).
    mutating func moveChapter(headingID: UUID, by delta: Int, clock: any WallClock) -> Bool {
        guard delta != 0, let range = chapterRange(headingID: headingID) else { return false }
        if delta < 0 {
            guard let above = blocks[..<range.lowerBound].lastIndex(where: \.isChapter) else { return false }
            return moveChapter(headingID: headingID, toOffset: above, clock: clock)
        }
        guard range.upperBound < blocks.count,
              let below = chapterRange(headingID: blocks[range.upperBound].id) else { return false }
        return moveChapter(headingID: headingID, toOffset: below.upperBound, clock: clock)
    }
}
