import AppKit
import AILink
import Observation
import OSLog
import WritingCore

/// Lets AI apps on this Mac read the open documents and, if allowed, add versions and blocks (SPEC §11, AI access). Off by default
/// (`Preferences.allowsAIAccess`). While on, listens on a socket in the app's container for
/// the helper `blockwriter-mcp`, which the AI app starts; nothing listens while off.
@Observable
final class AIAccess {
    static let shared = AIAccess()

    enum Status: Equatable {
        case off, on
        case failed(String)
    }

    private(set) var status: Status = .off
    @ObservationIgnored private var listener: LinkListener?

    /// Starts or stops listening to match the setting.
    func update(allowed: Bool, path: String = NSHomeDirectory() + "/" + LinkSocket.fileName) {
        guard allowed else {
            listener?.stop()
            listener = nil
            status = .off
            return
        }
        guard listener == nil else { return }
        do {
            listener = try LinkListener(path: path) { call in await AIAccess.answer(call) }
            status = .on
        } catch {
            Logger(subsystem: "com.emildrahos.blockwriter", category: "ai-access").error("listening failed: \(String(describing: error), privacy: .public)")
            status = .failed(error == .inUse ? "Another copy of Blockwriter is already connected. Quit it, then turn this off and on again."
                                             : "Blockwriter couldn't start listening for AI apps. Turn this off and on again.")
        }
    }

    // MARK: Open documents

    private struct Entry {
        var id: String
        weak var store: DocumentStore?
        weak var document: NSDocument?
    }

    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var lastID = 0

    /// Called for each document window. Ids are short and only valid while the document is open.
    func register(_ store: DocumentStore, document: NSDocument) {
        entries.removeAll { $0.store == nil || $0.document == nil || $0.store === store }
        lastID += 1
        entries.append(Entry(id: String(lastID), store: store, document: document))
    }

    /// Open documents, frontmost first.
    private var openDocuments: [(id: String, store: DocumentStore)] {
        let open = NSDocumentController.shared.documents
        let front = NSApp.orderedDocuments
        func rank(_ document: NSDocument) -> Int { front.firstIndex { $0 === document } ?? front.count }
        return entries.compactMap { entry -> (id: String, store: DocumentStore, rank: Int)? in
            guard let store = entry.store, let document = entry.document, open.contains(where: { $0 === document }) else { return nil }
            return (entry.id, store, rank(document))
        }
        .sorted { $0.rank < $1.rank }
        .map { ($0.id, $0.store) }
    }

    // MARK: Answers

    static func answer(_ call: ToolCall) -> ToolReply { shared.answer(call) }

    private func answer(_ call: ToolCall) -> ToolReply {
        guard Preferences.shared.allowsAIAccess else {
            return ToolReply("AI access is turned off in Blockwriter's settings.", isError: true)
        }
        let documents = openDocuments
        guard !documents.isEmpty else { return ToolReply("No document is open in Blockwriter. Ask the user to open one.", isError: true) }
        let list = documents.map { id, store in
            let stats = store.statistics
            return "<document id=\"\(id)\" title=\"\(store.title)\" blocks=\"\(stats.blocks)\" chapters=\"\(stats.chapters)\" words=\"\(stats.finalCopy.words)\"/>"
        }.joined(separator: "\n")
        if call.tool == Tools.listDocuments { return ToolReply(list) }

        let store: DocumentStore
        if let wanted = call.document {
            guard let found = documents.first(where: { $0.id == wanted }) else {
                return ToolReply("There is no open document with id \"\(wanted)\". Open documents:\n\(list)", isError: true)
            }
            store = found.store
        } else if call.tool == Tools.readSelection {
            store = documents[0].store                          // "this block" is in the window in front
        } else {
            guard documents.count == 1 else {
                return ToolReply("Several documents are open. Say which one with \"document\":\n\(list)", isError: true)
            }
            store = documents[0].store
        }
        do throws(WritingDocument.ReadingError) {
            switch call.tool {
            case Tools.readDocument:
                return ToolReply("Title: \(store.title)\n" + (try store.document.reading(startAt: call.startAt, includeParked: call.includeParked ?? false, focus: store.readingFocus)))
            case Tools.readSelection:
                guard let focus = store.readingFocus, let text = store.document.readingFocus(focus) else {
                    return ToolReply("Title: \(store.title)\nNo block is selected. Ask the user to click the one they mean.")
                }
                return ToolReply("Title: \(store.title)\n" + text)
            case Tools.readBlock:
                guard let block = call.block else { return ToolReply("\"block\" is missing.", isError: true) }
                return ToolReply(try store.document.readingVersions(of: block))
            case Tools.addVersions:
                return addVersions(call, to: store)
            case Tools.addBlocks:
                return try addBlocks(call, to: store)
            default:
                return ToolReply("This version of Blockwriter doesn't know the tool \"\(call.tool)\".", isError: true)
            }
        } catch {
            switch error {
            case .unknownBlock(let id):
                return ToolReply("There is no block with id \"\(id)\". It may have been removed: read the document again.", isError: true)
            }
        }
    }

    /// Why the document can't be changed, if so.
    private func refusal(for store: DocumentStore) -> ToolReply? {
        guard Preferences.shared.allowsAIVersions else {
            return ToolReply("The user hasn't allowed changes. They can turn on Settings ▸ AI Access ▸ \"Let AI apps add versions and blocks\" in Blockwriter. "
                             + "Until then, suggest the changes in your answer.", isError: true)
        }
        guard !store.isReadOnly else {
            return ToolReply("This document was made by a newer version of Blockwriter and can't be changed.", isError: true)
        }
        return nil
    }

    private func addBlocks(_ call: ToolCall, to store: DocumentStore) throws(WritingDocument.ReadingError) -> ToolReply {
        if let refusal = refusal(for: store) { return refusal }
        let place: AIBlockPlace
        switch (call.after, call.before) {
        case (nil, nil): place = .end
        case (let after?, nil): place = .after(after)
        case (nil, let before?): place = .before(before)
        default: return ToolReply("Give either \"after\" or \"before\", not both. Nothing was added.", isError: true)
        }
        let ids = try store.addAIBlocks(call.text ?? "", at: place)
        guard !ids.isEmpty else { return ToolReply("\"text\" is empty. Nothing was added.", isError: true) }
        let lines = ids.compactMap { store.document.block(id: $0) }.map { block in
            "\(store.document.shortID(block.id)): \(block.isChapter ? "chapter" : "block"), rev \(block.currentVersion.revision), \"\(block.outlineTitle.prefix(40))\""
        }
        return ToolReply((["Added \(ids.count) \(ids.count == 1 ? "block" : "blocks"), in this order:"] + lines).joined(separator: "\n"))
    }

    private func addVersions(_ call: ToolCall, to store: DocumentStore) -> ToolReply {
        if let refusal = refusal(for: store) { return refusal }
        guard let versions = call.versions, !versions.isEmpty else { return ToolReply("\"versions\" is empty.", isError: true) }
        let outcomes = store.addAIVersions(versions.map { AIVersionRequest(block: $0.block, rev: $0.rev, text: $0.text) },
                                           onlyDiacritics: call.onlyDiacritics ?? false)
        var added: [String] = [], refused: [String] = []
        for (request, outcome) in zip(versions, outcomes) {
            switch outcome {
            case .added(_, let version, let rev): added.append("\(request.block): version \(version), rev \(rev)")
            case .unknownBlock: refused.append("\(request.block): there is no such block; read the document again")
            case .changedSinceRead: refused.append("\(request.block): the text changed since you read it; read it again")
            case .empty: refused.append("\(request.block): the new text is empty")
            case .sameText: refused.append("\(request.block): the text is the same as now")
            case .notOnlyDiacritics(let was?, let became?): refused.append("\(request.block): more than accents changed: \"\(was)\" became \"\(became)\"")
            case .notOnlyDiacritics: refused.append("\(request.block): more than accents changed: words or spacing differ")
            }
        }
        var lines = ["Added \(added.count) of \(versions.count) versions."]
        lines += added
        if !refused.isEmpty { lines += ["Not added:"] + refused }
        return ToolReply(lines.joined(separator: "\n"), isError: added.isEmpty)
    }

    // MARK: Connecting

    static var helper: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/blockwriter-mcp") }

    /// The server entry in the form most MCP apps use in their configuration.
    static func setup(helper: URL = AIAccess.helper) -> String {
        """
        {
          "mcpServers": {
            "blockwriter": {
              "command": "\(helper.path(percentEncoded: false))"
            }
          }
        }
        """
    }

    static func copySetup() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(setup(), forType: .string)
    }

    private static let claudeBundleID = "com.anthropic.claudefordesktop"
    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) }
    static var bundledExtension: URL? { Bundle.main.url(forResource: "Blockwriter", withExtension: "mcpb") }

    /// The extension looks for the app in Applications; from elsewhere it may not be found.
    static func isInApplications(_ app: URL = Bundle.main.bundleURL) -> Bool {
        app.deletingLastPathComponent().lastPathComponent == "Applications"
    }

    /// Hands the bundled extension to Claude Desktop, which asks the user to install it.
    static func addToClaudeDesktop() {
        guard let file = bundledExtension, let claude = claudeApp else { return }
        NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration())
    }
}
