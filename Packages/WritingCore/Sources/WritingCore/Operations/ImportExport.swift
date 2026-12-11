import Foundation

/// Splitting plain text into blocks (SPEC §5.15) and the export formats (SPEC §5.14).
public enum TextImport {
    /// Splits on blank lines: one or more empty (or whitespace-only) lines end a block.
    /// Line endings are normalised to `\n`; each block is trimmed of surrounding
    /// whitespace; empty blocks are dropped. Lines inside a block stay as they are.
    public static func blocks(from text: String) -> [String] {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var result: [String] = []
        var current: [Substring] = []
        func flush() {
            let block = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !block.isEmpty { result.append(block) }
            current.removeAll()
        }
        for line in normalised.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) { flush() } else { current.append(line) }
        }
        flush()
        return result
    }
}

extension WritingDocument {
    /// A new document from imported text (SPEC §5.15): each block gets v1 with
    /// `origin = .imported`, timestamps at import time. Empty text gives one empty block.
    public static func imported(text: String, title: String = "", clock: any WallClock) -> WritingDocument {
        let now = clock.now()
        let texts = TextImport.blocks(from: text)
        guard !texts.isEmpty else {
            var doc = WritingDocument.new(clock: clock)
            doc.title = title
            return doc
        }
        var doc = WritingDocument(title: title, blocks: texts.map { Block.withText($0, at: now, origin: .imported) },
                                  createdAt: now)
        doc.markEdited(at: now)
        return doc
    }

    /// Paste as Blocks (SPEC §5.15): inserts the split text as new blocks after
    /// `blockID` (in its list), or at the end of the active blocks when `nil`.
    /// Returns the new block ids (empty if there was nothing to insert).
    @discardableResult
    public mutating func insertBlocks(fromText text: String, after blockID: UUID?, clock: any WallClock) -> [UUID] {
        let texts = TextImport.blocks(from: text)
        guard !texts.isEmpty else { return [] }
        let now = clock.now()
        let new = texts.map { Block.withText($0, at: now, origin: .imported) }
        if let blockID, let loc = location(of: blockID) {
            modifyList(loc.list) { $0.insert(contentsOf: new, at: loc.index + 1) }
        } else {
            blocks.append(contentsOf: new)
        }
        markEdited(at: now)
        return new.map(\.id)
    }

    /// The final copy with Markdown markers stripped (SPEC §5.14, plain text export).
    public var finalCopyPlainText: String {
        finalCopyBlocks.map(MarkdownScanner.stripMarkers).joined(separator: "\n\n")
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
