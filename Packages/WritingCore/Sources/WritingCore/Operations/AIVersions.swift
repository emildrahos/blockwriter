import Foundation

// Versions added by a connected AI app (SPEC §11, AI access). The user's text is never
// replaced: each change is a new version based on the one the AI read.

/// A new wording for one block or chapter title.
public struct AIVersionRequest: Sendable, Equatable {
    /// Short block id from `WritingDocument.reading`.
    public var block: String
    /// The `rev` the AI read: proves the new text answers the text that is there now.
    public var rev: String
    public var text: String

    public init(block: String, rev: String, text: String) {
        self.block = block
        self.rev = rev
        self.text = text
    }
}

public enum AIVersionOutcome: Sendable, Equatable {
    case added(blockID: UUID, version: Int, rev: String)
    case unknownBlock
    /// Edited, or another version chosen, since the AI read it.
    case changedSinceRead
    case empty
    case sameText
    /// Only accents were to change, but this word did too (`nil` = words added or removed).
    case notOnlyDiacritics(was: String?, became: String?)
}

extension Version {
    /// Changes with the text and with the version shown. Not a secret, only a check.
    public var revision: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325                // FNV-1a: stable between launches
        for byte in id.uuidString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(format: "%08x", UInt32(truncatingIfNeeded: hash ^ (hash >> 32)))
    }
}

extension WritingDocument {
    /// Adds a version marked as AI to each requested block and makes it current. What can't be
    /// done is skipped and reported; one outcome per request, in order.
    ///
    /// Doesn't count as writing: no active time, no daily words, and `lastEditedAt` stays the
    /// user's own last edit (the next typed edit measures its pause from there).
    public mutating func addAIVersions(_ requests: [AIVersionRequest], onlyDiacritics: Bool,
                                       clock: any WallClock) -> [AIVersionOutcome] {
        // Ids are resolved first: they don't change while versions are added.
        let ids = requests.map { block(shortID: $0.block)?.id }
        return zip(requests, ids).map { request, id in
            guard let id, let block = block(id: id) else { return .unknownBlock }
            let base = block.currentVersion
            guard base.revision == request.rev else { return .changedSinceRead }
            let text = block.isChapter ? Block.titleLine(request.text) : Self.normalized(request.text)
            guard !text.allSatisfy(\.isWhitespace) else { return .empty }
            let old = block.isChapter ? block.chapterTitle : Self.normalized(base.text)
            guard text != old else { return .sameText }
            if onlyDiacritics, let word = Self.changeBeyondDiacritics(from: old, to: text) {
                return .notOnlyDiacritics(was: word.was, became: word.became)
            }
            let now = clock.now()
            let version = Version(number: block.nextVersionNumber, text: text, basedOnVersionID: base.id, creation: .duplicate,
                                  createdAt: now, firstEditedAt: now, lastEditedAt: now, author: .ai)
            updateBlock(id: id) { block in
                block.versions.append(version)
                block.currentVersionID = version.id
                block.referenceVersionID = nil                  // the text it was made from shows below
            }
            return .added(blockID: id, version: version.number, rev: version.revision)
        }
    }

    /// Line breaks as in the app; none left over around the text.
    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .newlines)
    }

    /// The first word that differs in more than accents, or `nil` if none does.
    static func changeBeyondDiacritics(from old: String, to new: String) -> (was: String?, became: String?)? {
        func plain(_ text: some StringProtocol) -> String { text.folding(options: .diacriticInsensitive, locale: nil) }
        guard plain(old) != plain(new) else { return nil }
        let before = old.split(whereSeparator: \.isWhitespace), after = new.split(whereSeparator: \.isWhitespace)
        if let pair = zip(before, after).first(where: { plain($0) != plain($1) }) { return (String(pair.0), String(pair.1)) }
        return (nil, nil)
    }
}
