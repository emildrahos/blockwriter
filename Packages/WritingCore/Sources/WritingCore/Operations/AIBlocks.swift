import Foundation

// Blocks added by a connected AI app (SPEC §11, AI access).

/// Where new blocks go, by short block id from `WritingDocument.reading`.
public enum AIBlockPlace: Sendable, Equatable {
    case after(String)
    case before(String)
    /// The end of the document (not of the shelf).
    case end
}

extension Block {
    /// The whole block was added by an AI app and isn't kept or rejected yet.
    public var isNewFromAI: Bool { versions.count == 1 && currentVersion.needsReview }
}

extension WritingDocument {
    /// Splits the text like Paste as Blocks (blank lines, `## Title` = chapter) and inserts the
    /// blocks, marked as AI, in one place. Returns their ids; none if the text is empty.
    ///
    /// Like AI versions this doesn't count as writing. The empty block of a new document gives way,
    /// unless it is `focused` (then it goes when the cursor leaves it).
    public mutating func addAIBlocks(_ text: String, at place: AIBlockPlace, focused: UUID? = nil,
                                     clock: any WallClock) throws(ReadingError) -> [UUID] {
        var target = BlockLocation(list: .active, index: blocks.count)
        switch place {
        case .after(let id), .before(let id):
            guard let block = block(shortID: id), let found = location(of: block.id) else { throw .unknownBlock(id) }
            target = found
            if case .after = place { target.index += 1 }
        case .end: break
        }
        let now = clock.now()
        let new = TextImport.items(from: text).map { item -> Block in
            // No chapters on the shelf.
            var block = item.isChapter && target.list == .active
                ? Block.chapter(title: item.text, at: now) : Block.withText(item.text, at: now, origin: nil)
            block.currentVersion.author = .ai
            return block
        }
        guard !new.isEmpty else { return [] }
        let placeholder = blocks.count == 1 && blocks[0].isPristineEmpty && blocks[0].id != focused ? blocks[0].id : nil
        modifyList(target.list) { $0.insert(contentsOf: new, at: target.index) }
        if let placeholder, target.list == .active { blocks.removeAll { $0.id == placeholder } }
        return new.map(\.id)
    }
}
