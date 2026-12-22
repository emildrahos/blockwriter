import Foundation

/// Splitting plain text into blocks (SPEC §5.15) and the export formats (SPEC §5.14).
public enum TextImport {
    public struct Item: Sendable, Equatable {
        public var text: String
        /// `text` is a chapter title.
        public var isChapter: Bool

        public init(_ text: String, isChapter: Bool = false) {
            self.text = text
            self.isChapter = isChapter
        }

        func block(at date: Date) -> Block {
            isChapter ? .chapter(title: text, at: date, origin: .imported) : .withText(text, at: date, origin: .imported)
        }
    }

    /// Splits on blank lines: one or more empty (or whitespace-only) lines end a block.
    /// Line endings are normalised to `\n`; each block is trimmed of surrounding
    /// whitespace; empty blocks are dropped. Lines inside a block stay as they are.
    /// Markdown headings of level 1 and 2 become chapters, with or without blank lines around.
    public static func items(from text: String) -> [Item] {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var result: [Item] = []
        var current: [Substring] = []
        func flush() {
            let block = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !block.isEmpty { result.append(Item(block)) }
            current.removeAll()
        }
        for line in normalised.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) {
                flush()
            } else if let title = chapterTitle(in: line) {
                flush()
                result.append(Item(title, isChapter: true))
            } else {
                current.append(line)
            }
        }
        flush()
        return result
    }

    /// The title of a `# Title` or `## Title` line (closing `#`s dropped), else `nil`.
    private static func chapterTitle(in line: Substring) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...2).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        let withoutClosing = title.trimmingSuffix("#")
        if withoutClosing.isEmpty { return nil }
        if withoutClosing.last?.isWhitespace == true { title = withoutClosing.trimmingCharacters(in: .whitespaces) }
        return title
    }
}

private extension String {
    func trimmingSuffix(_ character: Character) -> String {
        var s = Substring(self)
        while s.last == character { s.removeLast() }
        return String(s)
    }
}

extension WritingDocument {
    /// A new document from imported text (SPEC §5.15): each block gets v1 with
    /// `origin = .imported`, timestamps at import time. Empty text gives one empty block.
    public static func imported(text: String, title: String = "", clock: any WallClock) -> WritingDocument {
        let now = clock.now()
        let items = TextImport.items(from: text)
        guard !items.isEmpty else {
            var doc = WritingDocument.new(clock: clock)
            doc.title = title
            return doc
        }
        var doc = WritingDocument(title: title, blocks: items.map { $0.block(at: now) },
                                  createdAt: now)
        doc.markEdited(at: now)
        return doc
    }

    /// Paste as Blocks (SPEC §5.15): inserts the split text as new blocks after
    /// `blockID` (in its list), or at the end of the active blocks when `nil`.
    /// Returns the new block ids (empty if there was nothing to insert).
    @discardableResult
    public mutating func insertBlocks(fromText text: String, after blockID: UUID?, clock: any WallClock) -> [UUID] {
        var items = TextImport.items(from: text)
        guard !items.isEmpty else { return [] }
        let loc = blockID.flatMap { location(of: $0) }
        // No chapters on the shelf: there a heading becomes an ordinary block.
        if loc?.list == .parked { for i in items.indices { items[i].isChapter = false } }
        let now = clock.now()
        let new = items.map { $0.block(at: now) }
        if let loc {
            modifyList(loc.list) { $0.insert(contentsOf: new, at: loc.index + 1) }
        } else {
            blocks.append(contentsOf: new)
        }
        markEdited(at: now)
        return new.map(\.id)
    }

    /// The final copy with Markdown markers stripped (SPEC §5.14, plain text export).
    public var finalCopyPlainText: String {
        finalCopyItems.map { MarkdownScanner.stripMarkers($0.text) }.joined(separator: "\n\n")
    }

    /// Export file contents. Both end with a single newline.
    public func exportText(_ format: ExportFormat) -> String {
        let body = format == .markdown ? finalCopyMarkdown : finalCopyPlainText
        return body.isEmpty ? "" : body + "\n"
    }
}

public enum ExportFormat: Sendable, CaseIterable {
    case markdown
    case plainText

    public var fileExtension: String { self == .markdown ? "md" : "txt" }
}
