import AppKit
import AILink
import SwiftUI
import Testing
import WritingCore
@testable import Blockwriter

@Suite("AI access", .serialized)
@MainActor
struct AIAccessTests {
    /// Asks like the helper does: through the socket, off the main thread.
    private func ask(_ call: ToolCall, _ path: String) async -> ToolReply? {
        await Task.detached { LinkSocket.send(call, to: path, timeout: 5) }.value
    }

    private func open(_ text: String) async throws -> NSDocument {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID()).blockwriter")
        let doc = WritingDocument.imported(text: text, clock: ManualClock())
        try DocumentPackage.makeFileWrapper(doc).write(to: file, originalContentsURL: nil)
        let (document, _) = try await NSDocumentController.shared.openDocument(withContentsOf: file, display: true)
        // The content can arrive after the window.
        for _ in 0..<60 where (Self.canvas(in: document.windowControllers.first?.window?.contentView)?.store?.loadCount ?? 0) == 0 {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
        return document
    }

    @Test func offByDefaultAndNothingListens() async {
        #expect(!Preferences.shared.allowsAIAccess && AIAccess.shared.status == .off)
        #expect(await ask(ToolCall(tool: Tools.listDocuments), NSTemporaryDirectory() + "c.sock") == nil)
        #expect(AIAccess.answer(ToolCall(tool: Tools.listDocuments)).isError)
    }

    @Test func readsOpenDocumentsWhileOn() async throws {
        let path = NSTemporaryDirectory() + "c.sock"
        AIAccess.shared.update(allowed: true, path: path)      // not the real path: a running copy may use it
        Preferences.shared.allowsAIAccess = true
        defer { Preferences.shared.allowsAIAccess = false }
        #expect(AIAccess.shared.status == .on)

        let first = try await open("## Úvod\n\nPříliš žluťoučký kůň\n\nDruhý odstavec")
        defer { first.close() }
        let list = try #require(await ask(ToolCall(tool: Tools.listDocuments), path))
        #expect(!list.isError && list.text.contains("blocks=\"2\" chapters=\"1\" words=\"6\""), "\(list.text)")
        let text = try #require(await ask(ToolCall(tool: Tools.readDocument), path)).text
        #expect(text.hasPrefix("Title: claude-") && text.contains(">Úvod</chapter>") && text.contains("Příliš žluťoučký kůň"))
        #expect(!first.isDocumentEdited)                            // reading changes nothing

        // Two documents: Claude has to say which.
        let second = try await open("Something else")
        let unclear = try #require(await ask(ToolCall(tool: Tools.readDocument), path))
        #expect(unclear.isError && unclear.text.components(separatedBy: "<document ").count == 3)
        let front = try #require(unclear.text.firstMatch(of: /<document id="(\d+)"/)).1
        let frontText = try #require(await ask(ToolCall(tool: Tools.readDocument, document: String(front)), path)).text
        #expect(frontText.contains("Something else"), "\(unclear.text)\n\(frontText)")
        #expect(try #require(await ask(ToolCall(tool: Tools.readBlock, document: String(front), block: "nope"), path)).isError)

        // Closed documents are gone at once; so is everything after turning it off.
        second.close()
        #expect(try #require(await ask(ToolCall(tool: Tools.readDocument), path)).text.contains("Úvod"))
        Preferences.shared.allowsAIAccess = false
        #expect(await ask(ToolCall(tool: Tools.listDocuments), path) == nil && AIAccess.shared.status == .off)
    }

    /// The whole way of the Czech example: read, send corrected text, one ⌘Z takes it all back.
    @Test func addsDiacriticsAsNewVersions() async throws {
        let path = NSTemporaryDirectory() + "c.sock"
        AIAccess.shared.update(allowed: true, path: path)
        Preferences.shared.allowsAIAccess = true
        defer { Preferences.shared.allowsAIAccess = false; Preferences.shared.allowsAIVersions = false }
        let document = try await open("## Uvod\n\nPrilis zlutoucky kun\n\nupel dabelske ody\n\nBeze zmeny")
        defer { document.close() }
        let store = try #require(Self.canvas(in: document.windowControllers.first?.window?.contentView)?.store)

        let text = try #require(await ask(ToolCall(tool: Tools.readDocument), path)).text
        let read = text.matches(of: /<block id="(\w+)" rev="(\w+)"[^>]*>\n(.*)\n/).map { (String($0.1), String($0.2), String($0.3)) }
        #expect(read.map(\.2) == ["Prilis zlutoucky kun", "upel dabelske ody", "Beze zmeny"])
        let corrected = ToolCall(tool: Tools.addVersions, versions: [
            .init(block: read[0].0, rev: read[0].1, text: "Příliš žluťoučký kůň"),
            .init(block: read[1].0, rev: read[1].1, text: "úpěl ďábelské ódy"),
            .init(block: read[2].0, rev: read[2].1, text: "Beze změn"),
        ], onlyDiacritics: true)

        // Reading alone doesn't allow it.
        let refused = try #require(await ask(corrected, path))
        #expect(refused.isError && refused.text.contains("hasn't allowed") && !document.isDocumentEdited)

        Preferences.shared.allowsAIVersions = true
        let before = store.document
        let reply = try #require(await ask(corrected, path))
        #expect(!reply.isError && reply.text.hasPrefix("Added 2 of 3 versions.") && reply.text.contains("\"zmeny\" became \"změn\""), "\(reply.text)")
        #expect(store.document.blocks.map(\.currentVersion.text) == ["Uvod", "Příliš žluťoučký kůň", "úpěl ďábelské ódy", "Beze zmeny"])
        #expect(store.document.blocks.map(\.currentVersion.isAI) == [false, true, true, false])
        #expect(store.focusedBlockID == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(document.isDocumentEdited || document.fileModificationDate != nil)

        store.undoManager?.undo()
        #expect(store.document.blocks == before.blocks)              // one step
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.focusedBlockID == nil)                         // undo doesn't start editing a block
        store.undoManager?.redo()
        #expect(store.document.blocks[1].currentVersion.isAI)

        // New blocks, by the same setting.
        let blocks = ToolCall(tool: Tools.addBlocks, text: "Nový odstavec\n\nDruhý", after: read[1].0)
        let added = try #require(await ask(blocks, path))
        #expect(!added.isError && added.text.hasPrefix("Added 2 blocks") && added.text.contains("\"Nový odstavec\""), "\(added.text)")
        #expect(store.texts == ["Uvod", "Příliš žluťoučký kůň", "úpěl ďábelské ódy", "Nový odstavec", "Druhý", "Beze zmeny"])
        #expect(try #require(await ask(ToolCall(tool: Tools.addBlocks, text: "x", after: "nope"), path)).text.contains("no block with id"))
        #expect(try #require(await ask(ToolCall(tool: Tools.addBlocks, text: "x", after: read[0].0, before: read[1].0), path)).isError)
        #expect(try #require(await ask(ToolCall(tool: Tools.addBlocks), path)).isError)
        Preferences.shared.allowsAIVersions = false
        #expect(try #require(await ask(blocks, path)).text.contains("hasn't allowed"))
        Preferences.shared.allowsAIVersions = true
        #expect(store.document.blocks.count == 6)

        // Where the user is.
        #expect(try #require(await ask(ToolCall(tool: Tools.readSelection), path)).text.contains("No block is selected"))
        store.focusDidChange(to: store.document.blocks[2].id, editing: true)
        store.selection = NSRange(location: 5, length: 8)
        let here = try #require(await ask(ToolCall(tool: Tools.readSelection), path))
        #expect(!here.isError && here.text.contains("In the chapter \"Uvod\"") && here.text.contains("<marked_text>ďábelské</marked_text>"), "\(here.text)")
        store.focusDidChange(to: store.document.blocks[0].id, editing: false)
        #expect(try #require(await ask(ToolCall(tool: Tools.readDocument), path)).text.contains(/<chapter [^>]*focus="selected">Uvod/))

        // The user edits; what the AI read before no longer counts.
        let again = try #require(await ask(corrected, path))
        #expect(again.isError && again.text.contains("changed since you read it"))
    }

    private static func canvas(in view: NSView?) -> CanvasDocumentView? {
        guard let view else { return nil }
        return (view as? CanvasDocumentView) ?? view.subviews.lazy.compactMap { canvas(in: $0) }.first
    }

    /// The block being edited gets the new text, the cursor stays in it; the mark shows without hovering.
    @Test func versionForTheBlockBeingEdited() async throws {
        let (store, undo) = try await TestSupport.store(["Prilis zlutoucky kun", "druhy"])
        let scroll = TestSupport.canvas(for: store)
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        let version = store.document.blocks[0].currentVersion
        TestSupport.step(undo) {
            _ = store.addAIVersions([AIVersionRequest(block: store.document.shortID(id), rev: version.revision, text: "Příliš žluťoučký kůň")],
                                    onlyDiacritics: true)
        }
        #expect(store.focusRequest?.target == FocusTarget(blockID: id, selection: nil, editing: true))
        store.focusDidChange(to: nil, editing: false)
        TestSupport.sync(scroll, store)
        let views = scroll.canvas.blockViews
        #expect(views[0].text == "Příliš žluťoučký kůň" && views[0].versionControl.title == "AI v2" && views[0].versionControl.alphaValue == 1)
        #expect(views[1].versionControl.title == "v1" && views[1].versionControl.alphaValue == 0)
        #expect(views[0].presentation.reference == nil)

        // Only selected: no reference. Editing: the user's own text shows below.
        store.focusDidChange(to: id, editing: false)
        TestSupport.sync(scroll, store)
        #expect(views[0].presentation.reference == nil)
        store.focusDidChange(to: id, editing: true)
        TestSupport.sync(scroll, store)
        #expect(views[0].presentation.reference?.text == "Prilis zlutoucky kun")
        TestSupport.step(undo) { store.switchFocusedVersion(by: -1) }
        TestSupport.sync(scroll, store)
        #expect(views[0].versionControl.title == "v1 / 2" && views[0].presentation.reference?.number == 2)
    }

    @Test func theAppCarriesTheHelperAndTheExtension() throws {
        #expect(FileManager.default.isExecutableFile(atPath: Bundle.main.bundlePath + "/Contents/Helpers/blockwriter-mcp"))
        #expect(try Data(contentsOf: #require(AIAccess.bundledExtension)).starts(with: Data("PK".utf8)))
        #expect(AIAccess.isInApplications(URL(filePath: "/Applications/Blockwriter.app")))
        #expect(!AIAccess.isInApplications(URL(filePath: "/Users/me/Downloads/Blockwriter.app")))
    }

    /// What "Copy Setup" gives other apps is valid and points at the helper in this app.
    @Test func setupForOtherApps() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: Data(AIAccess.setup().utf8)) as? [String: [String: [String: String]]])
        let command = try #require(json["mcpServers"]?["blockwriter"]?["command"])
        #expect(command == Bundle.main.bundlePath + "/Contents/Helpers/blockwriter-mcp")
        #expect(FileManager.default.isExecutableFile(atPath: command))
    }

    /// Renders a window with AI versions when RENDER=1: one selected.
    @Test func renderAIVersions() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let texts = ["Prilis zlutoucky kun upel dabelske ody.", "Rano vysli na cestu a dlouho nikdo nic nerekl.", "Vlastní odstavec beze změn."]
        let (store, undo) = try await TestSupport.store(texts)
        let requests = zip(store.document.blocks, ["Příliš žluťoučký kůň úpěl ďábelské ódy.", "Ráno vyšli na cestu a dlouho nikdo nic neřekl."]).map {
            AIVersionRequest(block: store.document.shortID($0.id), rev: $0.currentVersion.revision, text: $1)
        }
        TestSupport.step(undo) { _ = store.addAIVersions(requests, onlyDiacritics: true) }
        store.showsInspector = true
        let host = NSHostingViewFactory.make(store)
        host.frame.size = NSSize(width: 1300, height: 420)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(400))
        store.requestFocus(FocusTarget(blockID: store.document.blocks[0].id, selection: nil, editing: false))
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("ai-versions.png"))
    }

    /// Renders the settings tab when RENDER=1.
    @Test func renderSettings() throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let host = NSHostingView(rootView: AISettingsView().frame(width: 520))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("claude-settings.png"))
    }
}
