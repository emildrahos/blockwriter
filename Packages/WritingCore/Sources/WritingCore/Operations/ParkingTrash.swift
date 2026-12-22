import Foundation

// Parking (SPEC §5.6), Trash restore/empty (§5.7), notes & labels (§5.8).

extension WritingDocument {
    // MARK: - Parking

    /// Moves an active block to the parked shelf (at `index`, default end). Parking the
    /// last active block leaves a fresh empty one (SPEC §11). Version timestamps are untouched.
    @discardableResult
    public mutating func park(blockID: UUID, at index: Int? = nil, clock: any WallClock) -> Bool {
        moveBlock(blockID: blockID, to: .parked, at: index ?? parked.count, clock: clock)
    }

    /// Returns a parked block to the active list: at `index` if given (a drop), else to
    /// its original position (SPEC §11): after the block that was above it when parked if
    /// that block is still active, else its former index (clamped), else the end.
    @discardableResult
    public mutating func unpark(blockID: UUID, at index: Int? = nil, clock: any WallClock) -> Bool {
        guard let block = block(id: blockID) else { return false }
        return moveBlock(blockID: blockID, to: .active, at: index ?? originalIndex(of: block), clock: clock)
    }

    private func originalIndex(of block: Block) -> Int {
        guard let origin = block.parkedFrom else { return blocks.count }
        if let after = origin.afterBlockID {
            if let i = blocks.firstIndex(where: { $0.id == after }) { return i + 1 }
        } else if !blocks.isEmpty, origin.index == 0 {
            return 0
        }
        return min(max(origin.index, 0), blocks.count)
    }

    /// Moves a block to `list` so it lands before the block now at `index` there
    /// (`onMove`/drop semantics; clamped). Works within a list and across lists.
    /// Chapter headings can't be parked.
    @discardableResult
    public mutating func moveBlock(blockID: UUID, to target: BlockList, at index: Int, clock: any WallClock) -> Bool {
        guard let loc = location(of: blockID) else { return false }
        if loc.list == target { return moveBlock(blockID: blockID, toOffset: index, clock: clock) }
        guard !list(loc.list)[loc.index].isChapter else { return false }
        let now = clock.now()
        var block = modifyList(loc.list) { $0.remove(at: loc.index) }
        if target == .parked {
            block.parkedFrom = ParkedOrigin(index: loc.index, afterBlockID: loc.index > 0 ? blocks[loc.index - 1].id : nil)
        } else {
            block.parkedFrom = nil
        }
        // The lone placeholder left after parking everything gives way to an unparked block.
        if target == .active, blocks.count == 1, blocks[0].isPristineEmpty { blocks.removeAll() }
        modifyList(target) { list in list.insert(block, at: min(max(index, 0), list.count)) }
        if blocks.isEmpty { blocks.append(Block.empty(at: now)) }
        markEdited(at: now)
        return true
    }

    // MARK: - Trash

    /// Puts a trashed block back at its former index (clamped) in its former list.
    /// Returns its location.
    @discardableResult
    public mutating func restoreFromTrash(blockID: UUID, clock: any WallClock) -> BlockLocation? {
        guard let i = trash.firstIndex(where: { $0.block.id == blockID }) else { return nil }
        let item = trash.remove(at: i)
        let list: BlockList = item.wasParked ? .parked : .active
        // A lone pristine block (left after trashing everything) gives way to the restored one.
        if list == .active, blocks.count == 1, blocks[0].isPristineEmpty { blocks.removeAll() }
        let index = modifyList(list) { list -> Int in
            let index = min(max(item.formerIndex, 0), list.count)
            list.insert(item.block, at: index)
            return index
        }
        markEdited(at: clock.now())
        return BlockLocation(list: list, index: index)
    }

    /// Permanently deletes everything in the Trash. The only destructive operation;
    /// the app asks for confirmation first (SPEC §5.7).
    @discardableResult
    public mutating func emptyTrash() -> Int {
        let count = trash.count
        trash.removeAll()
        return count
    }

    // MARK: - Notes & labels (not content changes: no edit dates, SPEC §11)

    @discardableResult
    public mutating func setNote(_ note: String, blockID: UUID) -> Bool {
        updateBlock(id: blockID) { block -> Bool in
            guard block.note != note else { return false }
            block.note = note
            return true
        } ?? false
    }

    @discardableResult
    public mutating func setLabel(_ label: BlockLabel?, blockID: UUID) -> Bool {
        updateBlock(id: blockID) { block -> Bool in
            guard block.label != label else { return false }
            block.label = label
            return true
        } ?? false
    }
}
