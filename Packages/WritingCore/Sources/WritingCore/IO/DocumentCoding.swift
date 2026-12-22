import Foundation

public enum DocumentCodingError: Error, Equatable, LocalizedError {
    case missingDocumentJSON
    case missingSchemaVersion
    case newerSchemaUnreadable(Int)
    case noMigration(from: Int)
    case readOnly

    public var errorDescription: String? {
        switch self {
        case .missingDocumentJSON: "The document package does not contain document.json."
        case .missingSchemaVersion: "The document is damaged: it has no schema version."
        case .newerSchemaUnreadable(let v):
            "This document was saved by a newer version of the app (format \(v)) and cannot be opened."
        case .noMigration(let v): "There is no migration for document format \(v)."
        case .readOnly: "This document was opened read-only and cannot be saved."
        }
    }
}

/// The result of decoding a file.
public struct DecodedDocument: Sendable, Equatable {
    public var document: WritingDocument
    /// Set when the file's schema is newer than this app understands.
    /// Such documents are shown read-only and never saved (SPEC §3).
    public var newerSchemaVersion: Int?

    public var isReadOnly: Bool { newerSchemaVersion != nil }

    public init(document: WritingDocument, newerSchemaVersion: Int? = nil) {
        self.document = document
        self.newerSchemaVersion = newerSchemaVersion
    }
}

/// Deterministic JSON encoding (pretty, sorted keys, ISO-8601 UTC with
/// milliseconds) and schema-aware decoding with migrations.
public enum DocumentCoding {
    public static func encode(_ document: WritingDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(formatDate(date))
        }
        // Documents without chapters stay in format 1, so older app versions can still edit them.
        var document = document
        if !document.usesChapters { document.schemaVersion = 1 }
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data) throws -> DecodedDocument {
        let object = try JSONSerialization.jsonObject(with: data)
        guard var dict = object as? [String: Any] else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Top level is not an object"))
        }
        guard let version = dict["schemaVersion"] as? Int else {
            throw DocumentCodingError.missingSchemaVersion
        }

        if version > WritingDocument.currentSchemaVersion {
            // Best effort: unknown keys are ignored by the decoder.
            do {
                return DecodedDocument(document: try decoder().decode(WritingDocument.self, from: data).repaired(),
                                       newerSchemaVersion: version)
            } catch {
                throw DocumentCodingError.newerSchemaUnreadable(version)
            }
        }

        if version == WritingDocument.currentSchemaVersion {
            return DecodedDocument(document: try decoder().decode(WritingDocument.self, from: data).repaired())
        }

        try Migrations.migrate(&dict, from: version)
        let migrated = try JSONSerialization.data(withJSONObject: dict)
        return DecodedDocument(document: try decoder().decode(WritingDocument.self, from: migrated).repaired())
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let string = try c.decode(String.self)
            if let date = parseDate(string) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid ISO-8601 date: \(string)")
        }
        return decoder
    }

    private static let isoSeconds = Date.ISO8601FormatStyle()  // UTC, "2027-01-15T08:00:00Z"

    /// Exact millisecond formatting: `2027-01-15T08:00:00.123Z`.
    static func formatDate(_ date: Date) -> String {
        let ms = date.millisecondsSinceReferenceDate
        let seconds = ms >= 0 ? ms / 1000 : (ms - 999) / 1000   // floor division
        let remainder = ms - seconds * 1000
        let whole = Date(timeIntervalSinceReferenceDate: Double(seconds)).formatted(isoSeconds)
        return String(whole.dropLast()) + "." + String(format: "%03lld", remainder) + "Z"
    }

    /// Parses `yyyy-MM-ddTHH:mm:ss[.fff…]Z` exactly to the millisecond.
    static func parseDate(_ string: String) -> Date? {
        guard string.hasSuffix("Z") else { return nil }
        var body = String(string.dropLast())
        var ms: Int64 = 0
        if let dot = body.firstIndex(of: ".") {
            let fraction = body[body.index(after: dot)...]
            guard !fraction.isEmpty, fraction.allSatisfy(\.isNumber) else { return nil }
            let padded = (fraction + "000").prefix(3)
            ms = Int64(padded) ?? 0
            body = String(body[..<dot])
        }
        guard let whole = try? isoSeconds.parse(body + "Z") else { return nil }
        return Date(millisecondsSinceReferenceDate: whole.millisecondsSinceReferenceDate + ms)
    }
}

/// Schema migrations on the raw JSON object. Each step migrates from
/// version `n` to `n + 1` and must set `schemaVersion`.
public enum Migrations {
    typealias Step = @Sendable (inout [String: Any]) throws -> Void

    /// Keyed by the version the step migrates *from*.
    static let steps: [Int: Step] = [
        1: { _ in },      // 2 only added the optional `Block.kind`
    ]

    static func migrate(_ dict: inout [String: Any], from version: Int) throws {
        var v = version
        while v < WritingDocument.currentSchemaVersion {
            guard let step = steps[v] else { throw DocumentCodingError.noMigration(from: v) }
            try step(&dict)
            v += 1
            dict["schemaVersion"] = v
        }
    }
}
