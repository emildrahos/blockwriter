import AppKit
import UniformTypeIdentifiers
import WritingCore

/// Open/save panels for import and export (SPEC §5.14, §5.15). The sandbox's
/// user-selected read/write entitlement covers the chosen files.
@MainActor
enum FileTransfer {
    static let markdownType = UTType("net.daringfireball.markdown") ?? UTType(filenameExtension: "md") ?? .plainText

    /// Exports the final copy; the file name defaults to the document title.
    static func export(_ store: DocumentStore, as format: ExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .markdown ? markdownType : .plainText]
        panel.nameFieldStringValue = "\(store.title).\(format.fileExtension)"
        panel.canCreateDirectories = true
        let text = store.document.exportText(format)
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: write) }
        else { write(panel.runModal()) }
    }

    /// Asks for a .txt or .md file and hands back a new document built from it.
    static func importText(_ open: @escaping (WritingDocument) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, markdownType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try readText(url)
            open(WritingDocument.imported(text: text, title: url.deletingPathExtension().lastPathComponent,
                                          clock: SystemClock()))
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// UTF-8 first, then whatever encoding Foundation detects.
    static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8) { return text }
        var encoding = String.Encoding.utf8
        return try String(contentsOf: url, usedEncoding: &encoding)
    }
}
