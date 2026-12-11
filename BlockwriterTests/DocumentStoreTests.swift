import UniformTypeIdentifiers
import Foundation
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Document store")
@MainActor
struct DocumentStoreTests {
    @Test func typingUpdatesModelAndRegistersOneUndoStep() {
        let store = DocumentStore(clock: ManualClock())
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        let id = store.document.blocks[0].id

        undo.beginUndoGrouping()
        store.userEditedText("H", blockID: id)
        store.userEditedText("He", blockID: id)
        store.userEditedText("Hel", blockID: id)
        undo.endUndoGrouping()
        #expect(store.document.blocks[0].currentVersion.text == "Hel")

        undo.undo()
        #expect(store.document.blocks[0].currentVersion.text == "")
        undo.redo()
        #expect(store.document.blocks[0].currentVersion.text == "Hel")
    }

    @Test func snapshotRoundTripsThroughPackage() async throws {
        let store = DocumentStore(clock: ManualClock())
        store.userEditedText("Ahoj **světe**", blockID: store.document.blocks[0].id)
        let snapshot = try await store.snapshot(contentType: .blockwriterDocument)
        let wrapper = try DocumentPackage.makeFileWrapper(snapshot.document)
        let reread = try DocumentPackage.read(wrapper)
        #expect(reread.document == store.document)
    }

    @Test func readOnlyDocumentIgnoresEdits() async throws {
        let store = DocumentStore(clock: ManualClock())
        var doc = store.document
        doc.blocks[0].currentVersion.text = "frozen"
        try await store.apply(snapshot: DecodedDocument(document: doc, newerSchemaVersion: 2), previous: nil)
        #expect(store.isReadOnly)
        store.userEditedText("changed", blockID: doc.blocks[0].id)
        #expect(store.document.blocks[0].currentVersion.text == "frozen")
    }
}

@Suite("Document types after the rename")
@MainActor
struct DocumentTypeTests {
    @Test func newAndLegacyExtensionsAreDeclaredAndReadable() throws {
        // The bundle's own declarations (what Launch Services registers when the app is launched).
        let info = try #require(Bundle.main.infoDictionary)
        func extensions(_ key: String, _ id: String) -> [String] {
            let decls = info[key] as? [[String: Any]] ?? []
            let decl = decls.first { $0["UTTypeIdentifier"] as? String == id }
            let tags = decl?["UTTypeTagSpecification"] as? [String: Any]
            return tags?["public.filename-extension"] as? [String] ?? []
        }
        #expect(extensions("UTExportedTypeDeclarations", UTType.blockwriterDocument.identifier) == ["blockwriter"])
        #expect(extensions("UTImportedTypeDeclarations", UTType.legacyWritingDocument.identifier) == ["writing"])
        #expect(DocumentStore.readableContentTypes == [.blockwriterDocument, .legacyWritingDocument])
        #expect(Bundle.main.bundleIdentifier == "com.emildrahos.blockwriter")
    }

}
