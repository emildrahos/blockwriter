import Foundation

/// One find match (SPEC §5.17): a UTF-16 range in a block's current text.
public struct FindMatch: Equatable, Sendable {
    public var blockID: UUID
    public var list: BlockList
    public var range: NSRange
}

extension WritingDocument {
    /// Matches of `query` in the current versions of active, then parked blocks, in
    /// reading order. Case- and diacritic-insensitive; trash and older versions are
    /// not searched.
    public func findMatches(_ query: String) -> [FindMatch] {
        findMatches(query) { TextSearch.ranges(of: query, in: $0.currentVersion.text) }
    }

    /// Same, with a caller-supplied per-block search (lets the app cache unchanged blocks).
    public func findMatches(_ query: String, rangesIn: (Block) -> [NSRange]) -> [FindMatch] {
        guard !query.isEmpty else { return [] }
        var matches: [FindMatch] = []
        for (list, blocks) in [(BlockList.active, blocks), (.parked, parked)] {
            for block in blocks {
                for range in rangesIn(block) { matches.append(FindMatch(blockID: block.id, list: list, range: range)) }
            }
        }
        return matches
    }

    /// Document-wide focus mode (SPEC §5.16). Not a content change.
    @discardableResult
    public mutating func setFocusMode(_ on: Bool) -> Bool {
        guard settings.focusMode != on else { return false }
        settings.focusMode = on
        return true
    }
}

public enum TextSearch {
    /// UTF-16 ranges of `query` in `text`, case- and diacritic-insensitive.
    public static func ranges(of query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let ns = text as NSString
        var result: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let found = ns.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: search)
            guard found.location != NSNotFound, found.length > 0 else { break }
            result.append(found)
            let next = NSMaxRange(found)
            search = NSRange(location: next, length: ns.length - next)
        }
        return result
    }
}
