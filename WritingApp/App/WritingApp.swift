import AppKit
import SwiftUI

@main
struct WritingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(editor: { store in
            DocumentWindow(store: store)
        }, makeDocument: { configuration, _ in
            DocumentStore(configuration: configuration)
        })
        .commands {
            // No printing in v1; frees ⇧⌘P for Park (SPEC §11).
            CommandGroup(replacing: .printItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Light mode only (SPEC §6).
        NSApp.appearance = NSAppearance(named: .aqua)
    }
}
