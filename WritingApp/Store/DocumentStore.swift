import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WritingCore

extension UTType {
    nonisolated static let writingDocument = UTType(exportedAs: "com.placeholder.writingapp.document", conformingTo: .package)
}

/// The store layer (SPEC §8): owns the document value, applies model
/// operations, registers undo (which also drives autosave) and exposes
/// state to the views.
@Observable
final class DocumentStore: Document {
    nonisolated static let readableContentTypes: [UTType] = [.writingDocument]

    private(set) var document: WritingDocument
    /// Set when the file was written by a newer app; the document is then read-only.
    private(set) var newerSchemaVersion: Int?

    var isReadOnly: Bool { newerSchemaVersion != nil }

    @ObservationIgnored var undoManager: UndoManager?
    @ObservationIgnored let clock: any WallClock
    @ObservationIgnored private weak var fileConfiguration: URLDocumentConfiguration?
    @ObservationIgnored private var typingGroup: TypingGroup?

    /// Typing within this many seconds in the same block/version is one undo step.
    static let typingCoalesceInterval: TimeInterval = 2

    private struct TypingGroup {
        var blockID: UUID
        var versionID: UUID
        var lastEdit: Date
        var endsWithNewline: Bool
    }

    init(configuration: URLDocumentConfiguration? = nil, clock: any WallClock = SystemClock()) {
        self.clock = clock
        self.fileConfiguration = configuration
        self.document = WritingDocument.new(clock: clock)
    }

    // MARK: Reading & writing (SwiftUI Document, macOS 27)

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<DecodedDocument> {
        FileWrapperDocumentReader(configuration) { wrapper in
            try DocumentPackage.read(wrapper)
        }
    }

    func apply(snapshot: sending DecodedDocument, previous: sending DecodedDocument?) async throws {
        document = snapshot.document
        newerSchemaVersion = snapshot.newerSchemaVersion
        typingGroup = nil
    }

    func snapshot(contentType: UTType) async throws -> sending DecodedDocument {
        var copy = document
        if let url = fileConfiguration?.fileURL {
            copy.title = url.deletingPathExtension().lastPathComponent
        }
        return DecodedDocument(document: copy, newerSchemaVersion: newerSchemaVersion)
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<DecodedDocument> {
        FileWrapperDocumentWriter(configuration) { snapshot, previous in
            // Never overwrite a file from a newer app version.
            if snapshot.isReadOnly { throw DocumentCodingError.readOnly }
            return try DocumentPackage.makeFileWrapper(snapshot.document, previous: previous)
        }
    }

    // MARK: Typing

    /// Called by the editor after every user text change in a block's current version.
    func userEditedText(_ text: String, blockID: UUID) {
        guard !isReadOnly, let block = document.block(id: blockID) else { return }
        let versionID = block.currentVersionID
        let oldText = block.currentVersion.text
        guard oldText != text else { return }

        let now = Date()
        let continues = typingGroup.map {
            $0.blockID == blockID && $0.versionID == versionID
                && now.timeIntervalSince($0.lastEdit) < Self.typingCoalesceInterval
                && !(text.hasSuffix("\n") && !$0.endsWithNewline)   // a new line starts a new undo step
        } ?? false

        if !continues {
            registerTextUndo(blockID: blockID, versionID: versionID, text: oldText)
            undoManager?.setActionName("Typing")
        }
        typingGroup = TypingGroup(blockID: blockID, versionID: versionID, lastEdit: now,
                                  endsWithNewline: text.hasSuffix("\n"))
        document.setCurrentText(text, blockID: blockID, clock: clock)
    }

    /// Ends the current typing undo group (e.g. on cursor jumps or focus changes).
    func breakTypingGroup() {
        typingGroup = nil
    }

    private func registerTextUndo(blockID: UUID, versionID: UUID, text: String) {
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let current = store.document.block(id: blockID)?.version(id: versionID)?.text ?? ""
                store.registerTextUndo(blockID: blockID, versionID: versionID, text: current)
                store.document.restoreText(text, blockID: blockID, versionID: versionID)
                store.typingGroup = nil
            }
        }
    }
}
