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
        try await Task.sleep(for: .milliseconds(500))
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
        #expect(try #require(await ask(ToolCall(tool: Tools.readDocument, document: String(front)), path)).text.contains("Something else"))
        #expect(try #require(await ask(ToolCall(tool: Tools.readBlock, document: String(front), block: "nope"), path)).isError)

        // Closed documents are gone at once; so is everything after turning it off.
        second.close()
        #expect(try #require(await ask(ToolCall(tool: Tools.readDocument), path)).text.contains("Úvod"))
        Preferences.shared.allowsAIAccess = false
        #expect(await ask(ToolCall(tool: Tools.listDocuments), path) == nil && AIAccess.shared.status == .off)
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
