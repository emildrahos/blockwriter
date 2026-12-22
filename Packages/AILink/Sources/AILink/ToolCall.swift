import Foundation

/// One tool call, sent by the helper to the app as a line of JSON.
public struct ToolCall: Codable, Sendable, Equatable {
    public var tool: String
    /// Which document (an id from `list_documents`); may be left out when only one is open.
    public var document: String?
    public var block: String?
    /// Continue a long document at this block.
    public var startAt: String?
    public var includeParked: Bool?
    public var versions: [NewVersion]?
    public var onlyDiacritics: Bool?
    /// New blocks: their text, and the block they go after or before.
    public var text: String?
    public var after: String?
    public var before: String?

    /// A new wording for a block, based on the text with this `rev`.
    public struct NewVersion: Codable, Sendable, Equatable {
        public var block: String
        public var rev: String
        public var text: String

        public init(block: String, rev: String, text: String) {
            self.block = block
            self.rev = rev
            self.text = text
        }
    }

    public init(tool: String, document: String? = nil, block: String? = nil, startAt: String? = nil, includeParked: Bool? = nil,
                versions: [NewVersion]? = nil, onlyDiacritics: Bool? = nil,
                text: String? = nil, after: String? = nil, before: String? = nil) {
        self.tool = tool
        self.document = document
        self.block = block
        self.startAt = startAt
        self.includeParked = includeParked
        self.versions = versions
        self.onlyDiacritics = onlyDiacritics
        self.text = text
        self.after = after
        self.before = before
    }
}

/// The app's answer: text for the AI, or a problem in words it can act on.
public struct ToolReply: Codable, Sendable, Equatable {
    public var text: String
    public var isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

/// The tools offered to AI apps (SPEC §11, AI access). Nothing replaces or deletes the user's text.
public enum Tools {
    public static let listDocuments = "list_documents"
    public static let readDocument = "read_document"
    public static let readBlock = "read_block"

    public static let readSelection = "read_selection"
    public static let addVersions = "add_versions"
    public static let addBlocks = "add_blocks"

    static let names = [listDocuments, readDocument, readSelection, readBlock, addVersions, addBlocks]

    static var definitions: [[String: Any]] {
        let document: [String: Any] = [
            "type": "string",
            "description": "Document id from list_documents. Can be left out when only one document is open.",
        ]
        return [
            tool(listDocuments, "List open documents",
                 "Lists the documents open in Blockwriter with their ids, titles and sizes, the frontmost first.", [:]),
            tool(readDocument, "Read a document",
                 "Reads an open document as it is right now, unsaved changes included: its chapters and blocks in order, "
                    + "each with its id and the version currently shown. The one the user is in is marked focus=\"editing\" or focus=\"selected\". Long documents come in parts; "
                    + "the end of a part says how to get the next one.",
                 ["document": document,
                  "start_at": ["type": "string", "description": "Block id to continue from, as given at the end of the previous part."],
                  "include_parked": ["type": "boolean",
                                     "description": "Also include parked blocks: text set aside, not part of the finished document. Default false."]]),
            tool(readSelection, "Read the selected block",
                 "Reads the block or chapter title the user has selected or is editing right now, with its id, its chapter and any text "
                    + "marked in it. Use it when the user says \"this block\", \"this paragraph\", \"here\" or \"the selected text\". "
                    + "Without a document id it looks at the frontmost document.",
                 ["document": ["type": "string", "description": "Document id from list_documents. Default: the frontmost document."]]),
            tool(readBlock, "Read a block's versions",
                 "Reads every version of one block or chapter title, for comparing earlier wordings.",
                 ["document": document,
                  "block": ["type": "string", "description": "Block id from read_document."]], required: ["block"]),
            tool(addVersions, "Add new versions of blocks",
                 "Adds a new version, marked as made by AI, to one or more blocks or chapter titles and shows it. A chapter title is one line. The user's text is kept as the previous "
                    + "version, and they can undo the whole call at once. Use it only when the user asked for changes. "
                    + "Send only blocks whose text really changes, each with its complete new text. "
                    + "Keep the Markdown marks (** and *) and everything the user didn't ask to change. "
                    + "For a long document, send about 20 blocks per call. "
                    + "The user has to allow this in Blockwriter's settings.",
                 ["document": document,
                  "versions": ["type": "array", "minItems": 1, "items": [
                      "type": "object",
                      "properties": ["block": ["type": "string", "description": "Block id from read_document."],
                                     "rev": ["type": "string", "description": "The block's rev as last read. If the text changed since, the change is refused."],
                                     "text": ["type": "string", "description": "The block's complete new text."]],
                      "required": ["block", "rev", "text"], "additionalProperties": false] as [String: Any]] as [String: Any],
                  "only_diacritics": ["type": "boolean",
                                      "description": "Set to true when only accents are to be added or corrected (e.g. Czech typed without them). "
                                          + "Blockwriter then refuses any text that differs in more than accents: letters, words, "
                                          + "punctuation, capitals and spacing must stay exactly the same."]],
                 required: ["versions"], readOnly: false),
            tool(addBlocks, "Add new blocks",
                 "Adds new text as new blocks, marked as made by AI, in one place of the document. The user keeps or rejects each block. "
                    + "Use it only when the user asked for new text in the document; to reword existing text use add_versions. "
                    + "A blank line starts a new block, usually one per paragraph. A line \"## Title\" starts a chapter: everything below it, "
                    + "up to the next title, then belongs to that chapter. Use ** and * for bold and italic, and no other Markdown. "
                    + "With neither after nor before, the blocks go to the end of the document. "
                    + "The user has to allow this in Blockwriter's settings.",
                 ["document": document,
                  "text": ["type": "string", "description": "The new text, blocks separated by blank lines."],
                  "after": ["type": "string", "description": "Block or chapter id the new blocks follow. After a chapter's id = at the start of that chapter."],
                  "before": ["type": "string", "description": "Block or chapter id the new blocks precede. Before a chapter's id = at the end of the chapter above it."]],
                 required: ["text"], readOnly: false),
        ]
    }

    private static func tool(_ name: String, _ title: String, _ description: String,
                             _ properties: [String: Any], required: [String] = [], readOnly: Bool = true) -> [String: Any] {
        ["name": name, "title": title, "description": description,
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any],
         "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false] as [String: Any]]
    }
}
