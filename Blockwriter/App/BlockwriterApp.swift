import AppKit
import SwiftUI
import WritingCore

@main
struct BlockwriterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(editor: { store in
            DocumentWindow(store: store)
        }, makeDocument: { configuration, _ in
            // File ▸ Import… hands its document over here (SPEC §5.15).
            DocumentStore(configuration: configuration, document: PendingImport.take())
        })
        .defaultSize(Preferences.shared.windowSize)
        .commands { WritingCommands() }

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Light, dark or system (Settings ▸ Appearance; SPEC §11).
        Preferences.shared.applyAppearance()
        ClaudeAccess.shared.update(allowed: Preferences.shared.allowsClaudeAccess)
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClaudeAccess.shared.update(allowed: false)              // removes the socket
    }
}

/// The document File ▸ Import… has prepared for the next new window.
@MainActor
enum PendingImport {
    private static var document: WritingDocument?

    static func set(_ doc: WritingDocument) { document = doc }

    static func take() -> WritingDocument? {
        defer { document = nil }
        return document
    }
}
