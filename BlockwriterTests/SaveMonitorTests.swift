import AppKit
import UniformTypeIdentifiers
import Testing
import WritingCore
@testable import Blockwriter

/// A document that records autosaves instead of writing files.
final class FakeDocument: NSDocument {
    var autosaves = 0
    var error: Error?
    nonisolated override class var autosavesInPlace: Bool { true }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping @Sendable (Error?) -> Void) {
        #expect(saveOperation == .saveOperation)
        autosaves += 1
        if let error { completionHandler(error); return }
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

    /// Registering an undo step is what marks the document unsaved. So typing on right after a
    /// save (⌘S mid-sentence) must not join the step from before it: it would never be saved.
    @Test func typingOnAfterASaveIsItsOwnStep() async throws {
        let (store, undo) = try await TestSupport.store(["a"])
        let id = store.document.blocks[0].id
        TestSupport.step(undo) { store.userEditedText("ab", blockID: id) }
        _ = try await store.snapshot(contentType: .blockwriterDocument)      // what a save does
        TestSupport.step(undo) { store.userEditedText("abc", blockID: id) }  // within the typing pause
        undo.undo()
        #expect(store.texts == ["ab"])
    }

    @Test func notesTypedAfterASaveOrUndoAreTheirOwnStep() async throws {
        let (store, undo) = try await TestSupport.store(["a"])
        let id = store.document.blocks[0].id
        func note() -> String { store.document.blocks[0].note }
        TestSupport.step(undo) { store.userEditedNote("n", blockID: id) }
        undo.undo()
        TestSupport.step(undo) { store.userEditedNote("m", blockID: id) }
        undo.undo()
        #expect(note() == "")
        undo.redo()
        #expect(note() == "m")
        TestSupport.step(undo) { store.userEditedNote("mn", blockID: id) }
        _ = try await store.snapshot(contentType: .blockwriterDocument)
        TestSupport.step(undo) { store.userEditedNote("mno", blockID: id) }
        undo.undo()
        #expect(note() == "mn")
    }

    @Test func failedSavesAreShownAndRetried() async throws {
        let (store, _) = try await TestSupport.store(["Hello"])
        let document = FakeDocument()
        document.fileURL = URL(fileURLWithPath: "/tmp/Test.blockwriter")
        document.fileType = UTType.blockwriterDocument.identifier
        document.error = CocoaError(.fileWriteOutOfSpace)
        document.updateChangeCount(.changeDone)
        let monitor = SaveMonitor(store: store)
        monitor.document = document

        let start = Date().addingTimeInterval(10)
        monitor.tick(now: start)
        guard case .failed(let reason) = store.saveStatus else { Issue.record("expected failed, got \(store.saveStatus)"); return }
        #expect(!reason.isEmpty && FooterText.saveHelp(store.saveStatus).contains(reason))
        #expect(FooterText.save(store.saveStatus, now: start) == "Couldn't save · ⌘S")
        monitor.tick(now: start.addingTimeInterval(1))             // still says so, without hammering the disk
        #expect(document.autosaves == 1 && store.saveStatus == .failed(reason))

        document.error = nil
        monitor.tick(now: start.addingTimeInterval(SaveMonitor.retryDelay + 1))
        #expect(document.autosaves == 2)
        guard case .saved = store.saveStatus else { Issue.record("expected saved, got \(store.saveStatus)"); return }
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
