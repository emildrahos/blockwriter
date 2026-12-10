import Foundation

/// Which list a block lives in.
public enum BlockList: Sendable, Equatable {
    case active
    case parked
}

public struct BlockLocation: Sendable, Equatable {
    public var list: BlockList
    public var index: Int
}

extension WritingDocument {
    public func location(of blockID: UUID) -> BlockLocation? {
        if let i = blocks.firstIndex(where: { $0.id == blockID }) { return BlockLocation(list: .active, index: i) }
        if let i = parked.firstIndex(where: { $0.id == blockID }) { return BlockLocation(list: .parked, index: i) }
        return nil
    }

    /// The block with `id` in the active or parked list.
    public func block(id: UUID) -> Block? {
        guard let loc = location(of: id) else { return nil }
        return loc.list == .active ? blocks[loc.index] : parked[loc.index]
    }

    /// Mutates the block with `id` in place. Returns `nil` if there is no such block.
    @discardableResult
    public mutating func updateBlock<R>(id: UUID, _ body: (inout Block) throws -> R) rethrows -> R? {
        guard let loc = location(of: id) else { return nil }
        switch loc.list {
        case .active: return try body(&blocks[loc.index])
        case .parked: return try body(&parked[loc.index])
        }
    }

    /// Records a content or structural change at `date` (SPEC §5.10, §11).
    public mutating func markEdited(at date: Date) {
        if firstEditedAt == nil { firstEditedAt = date }
        lastEditedAt = date
    }
}
