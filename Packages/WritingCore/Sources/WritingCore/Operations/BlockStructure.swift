import Foundation

/// Result of a split: the new block and where the cursor should go.
public struct SplitResult: Sendable, Equatable {
    public var newBlockID: UUID
    /// The new block is empty (split at the very end).
    public var newBlockIsEmpty: Bool
}

/// Result of a merge: the surviving (upper) block and the join point
/// (UTF-16 offset in its current text) where the cursor lands.
public struct MergeResult: Sendable, Equatable {
    public var blockID: UUID
    public var joinOffset: Int
}

extension WritingDocument {
    // MARK: - Lists

    func list(_ list: BlockList) -> [Block] {
        list == .active ? blocks : parked
    }

    mutating func modifyList<R>(_ list: BlockList, _ body: (inout [Block]) -> R) -> R {
        switch list {
        case .active: body(&blocks)
        case .parked: body(&parked)
        }
    }

    // MARK: - Create

    /// Inserts a new empty (never-edited) block into the active list at `index`
    /// (clamped). Returns its id. Counts as a structural change.
    @discardableResult
    public mutating func insertEmptyBlock(at index: Int, clock: any WallClock) -> UUID {
        let now = clock.now()
        let block = Block.empty(at: now)
        blocks.insert(block, at: min(max(index, 0), blocks.count))
        markEdited(at: now)
        return block.id
    }

    /// Inserts a new empty block directly below `blockID` in the same list.
    @discardableResult
    public mutating func insertEmptyBlock(below blockID: UUID, clock: any WallClock) -> UUID? {
        guard let loc = location(of: blockID) else { return nil }
        let now = clock.now()
        let block = Block.empty(at: now)
        modifyList(loc.list) { $0.insert(block, at: loc.index + 1) }
        markEdited(at: now)
        return block.id
    }

    // MARK: - Duplicate (SPEC §11)

    /// Copies a block directly below itself, in the same list: the current text becomes v1
    /// of the copy (written now, like a split), with the same label, note and reference
    /// setting. Other versions stay with the original. Adds no writing time or words.
    /// Returns the copy's id; `nil` when there is no text to copy.
    @discardableResult
    public mutating func duplicateBlock(blockID: UUID, clock: any WallClock) -> UUID? {
        guard let loc = location(of: blockID) else { return nil }
        let original = list(loc.list)[loc.index]
        guard !original.isChapter, !original.currentVersion.text.isEmpty else { return nil }
        let now = clock.now()
        var copy = Block.withText(original.currentVersion.text, at: now, origin: nil)
        copy.label = original.label
        copy.note = original.note
        copy.showsReference = original.showsReference
        modifyList(loc.list) { $0.insert(copy, at: loc.index + 1) }
        markEdited(at: now)
        return copy.id
    }

    // MARK: - Split (SPEC §5.5, §11)

    /// Splits the block's current version at `offset` (UTF-16, clamped).
    /// Text after the offset leaves the current version (a normal edit of it)
    /// and becomes v1 of a new block directly below, in the same list.
    /// Whitespace at the split point is trimmed on both sides. If nothing but
    /// whitespace follows the offset, the new block is empty and never-edited.
    @discardableResult
    public mutating func split(blockID: UUID, at offset: Int, clock: any WallClock) -> SplitResult? {
        guard let loc = location(of: blockID) else { return nil }
        let now = clock.now()
        let original = list(loc.list)[loc.index].currentVersion.text
        let ns = original as NSString
        let cut = min(max(offset, 0), ns.length)
        let upper = ns.substring(to: cut).trimmingTrailingWhitespace
        let lower = ns.substring(from: cut).trimmingLeadingWhitespace

        let newBlock = lower.isEmpty
            ? Block.empty(at: now, origin: .splitFrom(blockID))
            : Block.withText(lower, at: now, origin: .splitFrom(blockID))

        modifyList(loc.list) { list in
            if upper != original {
                list[loc.index].currentVersion.text = upper
                list[loc.index].currentVersion.markEdited(at: now)
            }
            list.insert(newBlock, at: loc.index + 1)
        }
        markEdited(at: now)
        return SplitResult(newBlockID: newBlock.id, newBlockIsEmpty: lower.isEmpty)
    }

    // MARK: - Merge (SPEC §5.5, §11)

    /// Appends the next block's current text to this block's current version,
    /// separated by a blank line, and moves the next block to the Trash.
    @discardableResult
    public mutating func mergeWithNext(blockID: UUID, clock: any WallClock) -> MergeResult? {
        guard let loc = location(of: blockID), loc.index + 1 < list(loc.list).count else { return nil }
        return merge(list: loc.list, upperIndex: loc.index, clock: clock)
    }

    /// Appends this block's current text to the previous block's current version.
    @discardableResult
    public mutating func mergeWithPrevious(blockID: UUID, clock: any WallClock) -> MergeResult? {
        guard let loc = location(of: blockID), loc.index > 0 else { return nil }
        return merge(list: loc.list, upperIndex: loc.index - 1, clock: clock)
    }

    /// Chapter headings don't merge with text.
    private mutating func merge(list listKind: BlockList, upperIndex: Int, clock: any WallClock) -> MergeResult? {
        let now = clock.now()
        let items = list(listKind)
        let upper = items[upperIndex]
        let lower = items[upperIndex + 1]
        guard !upper.isChapter, !lower.isChapter else { return nil }
        let upperText = upper.currentVersion.text
        let lowerText = lower.currentVersion.text

        let separator = (upperText.isEmpty || lowerText.isEmpty) ? "" : "\n\n"
        let merged = upperText + separator + lowerText
        let joinOffset = (upperText as NSString).length + (separator as NSString).length

        modifyList(listKind) { list in
            if merged != upperText {
                list[upperIndex].currentVersion.text = merged
                list[upperIndex].currentVersion.markEdited(at: now)
            }
            list.remove(at: upperIndex + 1)
        }
        // Nothing is lost: the lower block goes to the Trash with all its versions,
        // unless it is pristine-empty (SPEC §5.9).
        if !lower.isPristineEmpty {
            trash.insert(TrashedBlock(block: lower, trashedAt: now, formerIndex: upperIndex + 1,
                                      wasParked: listKind == .parked), at: 0)
        }
        markEdited(at: now)
        return MergeResult(blockID: upper.id, joinOffset: joinOffset)
    }

    // MARK: - Trash (SPEC §5.7)

    /// Moves a block from the active or parked list to the Trash (newest first).
    /// A pristine-empty block is simply discarded. If the active list becomes
    /// empty, a fresh empty block is added so there is always somewhere to write.
    @discardableResult
    public mutating func moveToTrash(blockID: UUID, clock: any WallClock) -> Bool {
        guard let loc = location(of: blockID) else { return false }
        let now = clock.now()
        let block = modifyList(loc.list) { $0.remove(at: loc.index) }
        if !block.isPristineEmpty {
            trash.insert(TrashedBlock(block: block, trashedAt: now, formerIndex: loc.index,
                                      wasParked: loc.list == .parked), at: 0)
        }
        if blocks.isEmpty {
            blocks.append(Block.empty(at: now))
        }
        markEdited(at: now)
        return true
    }

    // MARK: - Reorder (SPEC §5.4)

    /// Moves the block one position up (`-1`) or down (`+1`) within its list. A chapter
    /// heading takes its whole chapter along, past the neighbouring chapter.
    /// Only the document's edit date changes, never version timestamps.
    @discardableResult
    public mutating func moveBlock(blockID: UUID, by delta: Int, clock: any WallClock) -> Bool {
        guard let loc = location(of: blockID) else { return false }
        if list(loc.list)[loc.index].isChapter { return moveChapter(headingID: blockID, by: delta, clock: clock) }
        let target = loc.index + delta
        guard target >= 0, target < list(loc.list).count, delta != 0 else { return false }
        modifyList(loc.list) { list in
            let block = list.remove(at: loc.index)
            list.insert(block, at: target)
        }
        markEdited(at: clock.now())
        return true
    }

    /// Moves a block within its list so that it ends up before the block that is
    /// currently at `destination` (`destination == count` = end). Same semantics
    /// as SwiftUI's `onMove` / drop indices. A chapter heading takes its whole chapter
    /// along, to the nearest chapter boundary.
    @discardableResult
    public mutating func moveBlock(blockID: UUID, toOffset destination: Int, clock: any WallClock) -> Bool {
        guard let loc = location(of: blockID) else { return false }
        if list(loc.list)[loc.index].isChapter { return moveChapter(headingID: blockID, toOffset: destination, clock: clock) }
        let count = list(loc.list).count
        let dest = min(max(destination, 0), count)
        let finalIndex = dest > loc.index ? dest - 1 : dest
        guard finalIndex != loc.index else { return false }
        modifyList(loc.list) { list in
            let block = list.remove(at: loc.index)
            list.insert(block, at: finalIndex)
        }
        markEdited(at: clock.now())
        return true
    }

    // MARK: - Empty-content rule for blocks (SPEC §5.9, §11)

    /// Removes the block if its only version is empty and never edited, unless
    /// it is the last remaining active block. Not a structural change.
    @discardableResult
    public mutating func removeIfPristine(blockID: UUID) -> Bool {
        guard let loc = location(of: blockID) else { return false }
        let block = list(loc.list)[loc.index]
        guard block.isPristineEmpty else { return false }
        if loc.list == .active && blocks.count == 1 { return false }
        modifyList(loc.list) { _ = $0.remove(at: loc.index) }
        return true
    }

    /// The document as it is written to disk: pristine-empty versions and
    /// blocks are left out (keeping at least one active block). See SPEC §11.
    public func prunedForSaving() -> WritingDocument {
        var copy = self
        copy.pruneVersionsForSaving()
        copy.parked.removeAll { $0.isPristineEmpty }
        let kept = copy.blocks.filter { !$0.isPristineEmpty }
        copy.blocks = kept.isEmpty ? Array(copy.blocks.prefix(1)) : kept
        return copy
    }
}

extension Block {
    /// A block whose only version is empty and never edited.
    public var isPristineEmpty: Bool {
        versions.count == 1 && versions[0].isPristineEmpty
    }

    /// First non-empty line of the current version, without Markdown markers.
    public var outlineTitle: String {
        let text = MarkdownScanner.stripMarkers(currentVersion.text)
        return text.split(whereSeparator: \.isNewline)
            .lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }
}

extension String {
    var trimmingTrailingWhitespace: String {
        var s = Substring(self)
        while let last = s.last, last.isWhitespace { s.removeLast() }
        return String(s)
    }

    var trimmingLeadingWhitespace: String {
        String(drop { $0.isWhitespace })
    }
}
