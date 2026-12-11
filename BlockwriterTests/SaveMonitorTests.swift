import AppKit
import UniformTypeIdentifiers
import Testing
import WritingCore
@testable import Blockwriter

/// A document that records autosaves instead of writing files.
final class FakeDocument: NSDocument {
    var autosaves = 0
    nonisolated override class var autosavesInPlace: Bool { true }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping @Sendable (Error?) -> Void) {
        #expect(saveOperation == .saveOperation)
        autosaves += 1
        updateChangeCount(.changeCleared)
        completionHandler(nil)
    }
}

@Suite("Autosave and save status")
@MainActor
struct SaveMonitorTests {
    @Test func savesAfterAPauseAndReportsTheStatus() async throws {
        let (store, undo) = try await TestSupport.store(["Hello"])
        let document = FakeDocument()
        document.fileURL = URL(fileURLWithPath: "/tmp/Test.blockwriter")
        document.fileType = UTType.blockwriterDocument.identifier
        let monitor = SaveMonitor(store: store)
        monitor.document = document

        monitor.tick(now: Date())
        #expect(store.saveStatus == .unknown)                       // never saved in this session

        TestSupport.step(undo) { store.userEditedText("Hello there", blockID: store.document.blocks[0].id) }
        document.updateChangeCount(.changeDone)
        monitor.tick(now: Date())                                  // still typing
        #expect(store.saveStatus == .unsaved && document.autosaves == 0)

        monitor.tick(now: Date().addingTimeInterval(SaveMonitor.idleDelay + 0.5))   // after a pause
        #expect(document.autosaves == 1)
        guard case .saved = store.saveStatus else { Issue.record("expected saved, got \(store.saveStatus)"); return }

        monitor.tick(now: Date().addingTimeInterval(10))           // nothing new: no extra save
        #expect(document.autosaves == 1)
    }

    @Test func untitledDocumentsAskForAFile() async throws {
        let (store, _) = try await TestSupport.store(["Hello"])
        let monitor = SaveMonitor(store: store)
        let document = FakeDocument()                              // no fileURL
        monitor.document = document
        monitor.tick(now: Date())
        #expect(store.saveStatus == .notSavedYet)
    }

    @Test func footerWording() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(FooterText.save(.unsaved, now: now) == "Unsaved changes")
        #expect(FooterText.save(.saving, now: now) == "Saving…")
        #expect(FooterText.save(.notSavedYet, now: now) == "Not saved yet · ⌘S")
        #expect(FooterText.save(.unknown, now: now) == nil)
        #expect(FooterText.save(.saved(now), now: now)?.hasPrefix("Saved ") == true)
    }
}
