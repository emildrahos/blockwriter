import Foundation

/// The whole document. Pure value type; see SPEC §3.
public struct WritingDocument: Codable, Sendable, Equatable {
    /// 2 added chapter headings (`Block.kind`).
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var id: UUID
    /// Mirrors the file name (SPEC §11).
    public var title: String
    /// Active blocks, in final-copy order.
    public var blocks: [Block]
    /// Parked shelf, in order.
    public var parked: [Block]
    /// Removed blocks, newest first.
    public var trash: [TrashedBlock]
    public var createdAt: Date
    public var firstEditedAt: Date?
    public var lastEditedAt: Date?
    public var activeWritingSeconds: Double
    public var dailyLog: [DayLog]
    public var settings: DocumentSettings

    public init(
        schemaVersion: Int = WritingDocument.currentSchemaVersion,
        id: UUID = UUID(),
        title: String = "",
        blocks: [Block] = [],
        parked: [Block] = [],
        trash: [TrashedBlock] = [],
        createdAt: Date,
        firstEditedAt: Date? = nil,
        lastEditedAt: Date? = nil,
        activeWritingSeconds: Double = 0,
        dailyLog: [DayLog] = [],
        settings: DocumentSettings = DocumentSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.title = title
        self.blocks = blocks
        self.parked = parked
        self.trash = trash
        self.createdAt = createdAt
        self.firstEditedAt = firstEditedAt
        self.lastEditedAt = lastEditedAt
        self.activeWritingSeconds = activeWritingSeconds
        self.dailyLog = dailyLog
        self.settings = settings
    }

    /// A fresh document with one empty, never-edited block.
    public static func new(clock: any WallClock) -> WritingDocument {
        let now = clock.now()
        return WritingDocument(blocks: [Block.empty(at: now)], createdAt: now)
    }
}

/// Per-document settings (SPEC §11: app-wide preferences live elsewhere).
public struct DocumentSettings: Codable, Sendable, Equatable {
    public var hideAllReferences: Bool
    public var focusMode: Bool

    public init(hideAllReferences: Bool = false, focusMode: Bool = false) {
        self.hideAllReferences = hideAllReferences
        self.focusMode = focusMode
    }

    // Tolerant decoding: missing keys fall back to defaults.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hideAllReferences = try c.decodeIfPresent(Bool.self, forKey: .hideAllReferences) ?? false
        focusMode = try c.decodeIfPresent(Bool.self, forKey: .focusMode) ?? false
    }
}

public struct TrashedBlock: Codable, Sendable, Equatable {
    public var block: Block
    public var trashedAt: Date
    /// Index in the former list, for restoring to the original position.
    public var formerIndex: Int
    public var wasParked: Bool

    public init(block: Block, trashedAt: Date, formerIndex: Int, wasParked: Bool) {
        self.block = block
        self.trashedAt = trashedAt
        self.formerIndex = formerIndex
        self.wasParked = wasParked
    }
}

public struct DayLog: Codable, Sendable, Equatable {
    /// `yyyy-MM-dd`, local calendar day.
    public var day: String
    public var seconds: Double
    public var wordsAdded: Int

    public init(day: String, seconds: Double = 0, wordsAdded: Int = 0) {
        self.day = day
        self.seconds = seconds
        self.wordsAdded = wordsAdded
    }
}
