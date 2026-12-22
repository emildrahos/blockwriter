import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Window size", .serialized)
@MainActor
struct WindowSizeTests {
    /// The window a real File ▸ New / Open creates.
    private func window(of document: NSDocument) async throws -> NSWindow {
        for _ in 0..<40 {
            if let window = document.windowControllers.first?.window, window.isVisible { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
        return try #require(document.windowControllers.first?.window)
    }

    private func size(_ window: NSWindow) -> CGSize { window.contentRect(forFrameRect: window.frame).size }

    @Test func windowsOpenWithTheLastUsedSize() async throws {
        let prefs = Preferences.shared
        let saved = prefs.windowSize
        defer { prefs.windowSize = saved }
        let controller = NSDocumentController.shared
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("size-\(UUID()).blockwriter")
        let (store, _) = try await TestSupport.store(["Some text"])
        try DocumentPackage.makeFileWrapper(store.document).write(to: file, originalContentsURL: nil)
        defer { try? FileManager.default.removeItem(at: file) }

        prefs.windowSize = CGSize(width: 1000, height: 640)
        try await Task.sleep(for: .milliseconds(200))
        let new = try controller.openUntitledDocumentAndDisplay(true)
        let first = try await window(of: new)
        #expect(size(first) == CGSize(width: 1000, height: 640))

        first.setContentSize(CGSize(width: 900, height: 600))
        new.close()
        try await Task.sleep(for: .milliseconds(200))
        #expect(prefs.windowSize == CGSize(width: 900, height: 600))

        let (opened, _) = try await controller.openDocument(withContentsOf: file, display: true)
        let second = try await window(of: opened)
        #expect(size(second) == CGSize(width: 900, height: 600))
        opened.close()

        // Remembered on a bigger display: still fits this one.
        prefs.windowSize = CGSize(width: 6000, height: 4000)
        try await Task.sleep(for: .milliseconds(200))
        let big = try controller.openUntitledDocumentAndDisplay(true)
        let third = try await window(of: big)
        let screen = try #require(third.screen).visibleFrame
        #expect(third.frame.width <= screen.width && third.frame.height <= screen.height, "\(third.frame) in \(screen)")
        big.close()
    }
}
