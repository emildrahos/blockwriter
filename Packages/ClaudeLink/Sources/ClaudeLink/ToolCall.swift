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

    public init(tool: String, document: String? = nil, block: String? = nil, startAt: String? = nil, includeParked: Bool? = nil) {
        self.tool = tool
        self.document = document
        self.block = block
        self.startAt = startAt
        self.includeParked = includeParked
    }
}

/// The app's answer: text for Claude, or a problem in words it can act on.
public struct ToolReply: Codable, Sendable, Equatable {
    public var text: String
    public var isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

/// The tools offered to Claude. Read-only for now (SPEC §11, Claude access).
public enum Tools {
    public static let listDocuments = "list_documents"
    public static let readDocument = "read_document"
    public static let readBlock = "read_block"

    static let names = [listDocuments, readDocument, readBlock]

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
                    + "each block with its id and the version currently shown. Long documents come in parts; "
                    + "the end of a part says how to get the next one.",
                 ["document": document,
                  "start_at": ["type": "string", "description": "Block id to continue from, as given at the end of the previous part."],
                  "include_parked": ["type": "boolean",
                                     "description": "Also include parked blocks: text set aside, not part of the finished document. Default false."]]),
            tool(readBlock, "Read a block's versions",
                 "Reads every version of one block, for comparing earlier wordings.",
                 ["document": document,
                  "block": ["type": "string", "description": "Block id from read_document."]], required: ["block"]),
        ]
    }

    private static func tool(_ name: String, _ title: String, _ description: String,
                             _ properties: [String: Any], required: [String] = []) -> [String: Any] {
        ["name": name, "title": title, "description": description,
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any],
         "annotations": ["title": title, "readOnlyHint": true, "destructiveHint": false, "openWorldHint": false] as [String: Any]]
    }
}
