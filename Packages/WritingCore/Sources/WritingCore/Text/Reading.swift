import Foundation

/// The document as text for an AI model (SPEC §11, AI access): every block with a short id
/// and its current version. Margin notes and the Trash are private and never included.
extension WritingDocument {
    public enum ReadingError: Error, Equatable {
        case unknownBlock(String)
    }

    /// Characters per part; a longer document is read in several.
    public static let readingPartLength = 50_000

    /// Short, unique, stable ids: the start of the block's UUID (longer if two would clash).
    public func shortID(_ id: UUID) -> String { shortIDs[id] ?? id.uuidString.lowercased() }

    private var shortIDs: [UUID: String] {
        let ids = (blocks + parked).map(\.id)
        for length in [8, 13, 18] {
            let short = ids.map { String($0.uuidString.lowercased().prefix(length)) }
            if Set(short).count == ids.count { return Dictionary(uniqueKeysWithValues: zip(ids, short)) }
        }
        return [:]                                              // full ids
    }

    /// The active or parked block with this short (or full) id.
    public func block(shortID: String) -> Block? {
        let wanted = shortID.lowercased()
        let short = shortIDs
        return (blocks + parked).first { short[$0.id] == wanted || $0.id.uuidString.lowercased() == wanted }
    }

    /// One part of the document, from `startAt` (a short id) or the beginning.
    public func reading(startAt: String? = nil, includeParked: Bool = false,
                        partLength: Int = WritingDocument.readingPartLength) throws(ReadingError) -> String {
        let all = blocks.map { ($0, false) } + (includeParked ? parked.map { ($0, true) } : [])
        var index = 0
        if let startAt {
            guard let id = block(shortID: startAt)?.id, let found = all.firstIndex(where: { $0.0.id == id }) else {
                throw .unknownBlock(startAt)
            }
            index = found
        }
        let short = shortIDs
        var parts: [String] = []
        var length = 0
        while index < all.count {
            let (block, isParked) = all[index]
            let id = short[block.id] ?? block.id.uuidString.lowercased()
            let text = block.currentVersion.text
            let entry = block.isChapter
                ? "<chapter id=\"\(id)\">\(text)</chapter>"
                : "<block id=\"\(id)\" rev=\"\(block.currentVersion.revision)\" version=\"\(block.currentVersion.number)\" versions=\"\(block.versions.count)\"\(block.currentVersion.isAI ? " author=\"ai\"" : "")\(isParked ? " parked=\"true\"" : "")>\n\(text)\n</block>"
            if !parts.isEmpty, length + entry.count > partLength {
                parts.append("[The document continues. Read the next part with start_at \"\(id)\"\(includeParked ? " and include_parked true" : "").]")
                return parts.joined(separator: "\n")
            }
            parts.append(entry)
            length += entry.count
            index += 1
        }
        if !includeParked, !parked.isEmpty {
            parts.append("[End of the document. \(parked.count) parked \(parked.count == 1 ? "block" : "blocks") not shown.]")
        } else {
            parts.append("[End of the document.]")
        }
        return parts.joined(separator: "\n")
    }

    /// Every version of one block, oldest first.
    public func readingVersions(of shortID: String) throws(ReadingError) -> String {
        guard let block = block(shortID: shortID) else { throw .unknownBlock(shortID) }
        return block.versions.map { version in
            "<version number=\"\(version.number)\"\(version.id == block.currentVersionID ? " current=\"true\"" : "")\(version.isAI ? " author=\"ai\"" : "")>\n\(version.text)\n</version>"
        }.joined(separator: "\n")
    }
}
