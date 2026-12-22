import Foundation

public struct Block: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Ordered by `number`.
    public var versions: [Version]
    /// Version shown and used in the final copy.
    public var currentVersionID: UUID
    /// `nil` = automatic reference (SPEC §5.3).
    public var referenceVersionID: UUID?
    /// Per-block reference toggle (overridden by the global hide).
    public var showsReference: Bool
    /// Private margin note, never exported.
    public var note: String
    public var label: BlockLabel?
    public var createdAt: Date
    public var origin: BlockOrigin?
    /// Where a parked block came from, so unparking can put it back (SPEC §11).
    /// `nil` when not parked. Optional and omitted when nil: older files read fine.
    public var parkedFrom: ParkedOrigin?
    /// `nil` = ordinary text. Omitted when nil.
    public var kind: BlockKind?

    public init(
        id: UUID = UUID(),
        versions: [Version],
        currentVersionID: UUID,
        referenceVersionID: UUID? = nil,
        showsReference: Bool = true,
        note: String = "",
        label: BlockLabel? = nil,
        createdAt: Date,
        origin: BlockOrigin? = nil,
        kind: BlockKind? = nil
    ) {
        self.id = id
        self.versions = versions
        self.currentVersionID = currentVersionID
        self.referenceVersionID = referenceVersionID
        self.showsReference = showsReference
        self.note = note
        self.label = label
        self.createdAt = createdAt
        self.origin = origin
        self.kind = kind
    }

    /// A block with one empty, never-edited v1.
    public static func empty(at date: Date, origin: BlockOrigin? = nil) -> Block {
        let v1 = Version(number: 1, text: "", creation: .blank, createdAt: date)
        return Block(versions: [v1], currentVersionID: v1.id, createdAt: date, origin: origin)
    }

    /// A block whose v1 already contains text that counts as written now
    /// (split result, import).
    public static func withText(_ text: String, at date: Date, origin: BlockOrigin?) -> Block {
        var v1 = Version(number: 1, text: text, creation: .blank, createdAt: date)
        v1.firstEditedAt = date
        v1.lastEditedAt = date
        return Block(versions: [v1], currentVersionID: v1.id, createdAt: date, origin: origin)
    }

    public var currentVersionIndex: Int {
        // Invariant: currentVersionID always names an existing version.
        versions.firstIndex { $0.id == currentVersionID } ?? (versions.count - 1)
    }

    public var currentVersion: Version {
        get { versions[currentVersionIndex] }
        set { versions[currentVersionIndex] = newValue }
    }

    public func version(id: UUID) -> Version? {
        versions.first { $0.id == id }
    }

    /// Earliest `firstEditedAt` across versions.
    public var firstEditedAt: Date? {
        versions.compactMap(\.firstEditedAt).min()
    }

    /// Latest `lastEditedAt` across versions.
    public var lastEditedAt: Date? {
        versions.compactMap(\.lastEditedAt).max()
    }
}

/// Special blocks (schema 2).
public enum BlockKind: String, Codable, Sendable {
    /// A chapter heading: its text is the title. The chapter runs until the next heading.
    case chapter
}

public struct Version: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// 1, 2, 3… (SPEC §11: `max(existing) + 1`).
    public var number: Int
    /// Plain text with light Markdown.
    public var text: String
    public var basedOnVersionID: UUID?
    public var creation: VersionCreation
    public var createdAt: Date
    /// `nil` until the first text change.
    public var firstEditedAt: Date?
    public var lastEditedAt: Date?
    public var activeWritingSeconds: Double
    /// `nil` = written by the user. Omitted when nil: older files and apps read fine.
    public var author: VersionAuthor?
    /// `true` once the user has kept an AI version in the review; omitted otherwise.
    public var isReviewed: Bool?

    public init(
        id: UUID = UUID(),
        number: Int,
        text: String,
        basedOnVersionID: UUID? = nil,
        creation: VersionCreation,
        createdAt: Date,
        firstEditedAt: Date? = nil,
        lastEditedAt: Date? = nil,
        activeWritingSeconds: Double = 0,
        author: VersionAuthor? = nil
    ) {
        self.id = id
        self.number = number
        self.text = text
        self.basedOnVersionID = basedOnVersionID
        self.creation = creation
        self.createdAt = createdAt
        self.firstEditedAt = firstEditedAt
        self.lastEditedAt = lastEditedAt
        self.activeWritingSeconds = activeWritingSeconds
        self.author = author
    }

    public var isAI: Bool { author == .ai }
    /// Added by an AI app and not yet kept or rejected by the user.
    public var needsReview: Bool { isAI && isReviewed != true }

    /// Empty and never typed into: subject to the empty-content rule (SPEC §5.9).
    public var isPristineEmpty: Bool {
        text.isEmpty && firstEditedAt == nil
    }
}

/// Who made a version, when it wasn't the user (SPEC §11, AI access).
public enum VersionAuthor: String, Codable, Sendable {
    /// Added by a connected AI app. Stays when the user edits the version afterwards.
    case ai
}

public enum VersionCreation: String, Codable, Sendable {
    case blank
    case duplicate
}

public enum BlockLabel: String, Codable, Sendable, CaseIterable {
    case sage, clay, ochre, slate, plum, sand
}

/// Where a block came from. Encoded as readable JSON:
/// `{"kind":"splitFrom","blockID":"…"}` or `{"kind":"imported"}`.
public enum BlockOrigin: Codable, Sendable, Equatable {
    case splitFrom(UUID)
    case imported

    private enum CodingKeys: String, CodingKey { case kind, blockID }
    private enum Kind: String, Codable { case splitFrom, imported }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .splitFrom: self = .splitFrom(try c.decode(UUID.self, forKey: .blockID))
        case .imported: self = .imported
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .splitFrom(let id):
            try c.encode(Kind.splitFrom, forKey: .kind)
            try c.encode(id, forKey: .blockID)
        case .imported:
            try c.encode(Kind.imported, forKey: .kind)
        }
    }
}

/// The position a block had in the active list when it was parked.
public struct ParkedOrigin: Codable, Sendable, Equatable {
    /// Index in the active list at parking time.
    public var index: Int
    /// The active block directly above it then (`nil` = it was first).
    public var afterBlockID: UUID?

    public init(index: Int, afterBlockID: UUID?) {
        self.index = index
        self.afterBlockID = afterBlockID
    }
}
