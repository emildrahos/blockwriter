import Foundation
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Store: statistics")
@MainActor
struct StatisticsStoreTests {
    @Test func statisticsFollowEditsThroughTheCache() async throws {
        let (store, undo) = try await TestSupport.store(["One two", "Three"])
        #expect(store.statistics.finalCopy.words == 3)
        let id = store.document.blocks[0].id
        TestSupport.step(undo) { store.userEditedText("One two four", blockID: id) }
        #expect(store.statistics.finalCopy.words == 4)
        undo.undo()
        #expect(store.statistics.finalCopy.words == 3)
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.blank) }
        #expect(store.statistics.finalCopy.words == 1)          // empty current version of block 1
        #expect(store.statistics.writtenInTotal == 3)
        #expect(store.statistics.versionCount == 3)
    }

    @Test func typingThroughTheStoreCountsActiveTime() async throws {
        let clock = ManualClock()
        let (store, undo) = try await TestSupport.store(["A"], clock: clock)
        let id = store.document.blocks[0].id
        TestSupport.step(undo) { store.userEditedText("Ab", blockID: id) }
        clock.advance(by: 40)
        TestSupport.step(undo) { store.userEditedText("Abc", blockID: id) }
        #expect(store.document.activeWritingSeconds == 40)
        #expect(store.statistics.writingSeconds == 40)
        #expect(store.document.dailyLog.count == 1)
    }

    @Test func footerWording() async throws {
        let clock = ManualClock()
        var doc = WritingDocument(createdAt: clock.now())
        doc.blocks = [Block.withText("Jedna dvě tři.", at: clock.now(), origin: nil)]
        doc.firstEditedAt = clock.now()
        doc.lastEditedAt = clock.now()
        doc.activeWritingSeconds = 7 * 3600 + 40 * 60
        let stats = DocumentStatistics(doc)
        #expect(FooterText.counts(stats) == "1 block · 3 words")
        #expect(FooterText.characters(stats, withoutSpaces: false) == "14 characters")
        #expect(FooterText.characters(stats, withoutSpaces: true) == "12 characters without spaces")
        let parts = FooterText.time(stats, now: clock.now().addingTimeInterval(26 * 86_400))
        #expect(parts.count == 4)
        #expect(parts[1] == "26 days")
        #expect(parts[2] == "7 h 40 min writing")
        #expect(parts[3].hasPrefix("last edit"))
        #expect(FooterText.time(DocumentStatistics(WritingDocument.new(clock: clock)), now: clock.now()).isEmpty)
    }

    @Test func durations() {
        #expect(Formatters.duration(0) == "—")
        #expect(Formatters.duration(30) == "< 1 min")
        #expect(Formatters.duration(12 * 60) == "12 min")
        #expect(Formatters.duration(3 * 3600) == "3 h")
        #expect(Formatters.duration(7 * 3600 + 40 * 60) == "7 h 40 min")
    }
}

import AppKit
import SwiftUI

@Suite("Render: window")
@MainActor
struct WindowRenderTests {
    /// Renders the whole document window (sidebar, canvas, inspector, footer) when RENDER=1.
    @Test func renderWindow() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let clock = ManualClock(Date().addingTimeInterval(-26 * 86_400))
        let (store, undo) = try await TestSupport.store([
            "The opening paragraph, settled after a few tries.",
            "Příliš žluťoučký kůň úpěl ďábelské ódy.",
            "A closing line.",
        ], clock: clock)
        let id = store.document.blocks[1].id
        clock.set(Date().addingTimeInterval(-3 * 3600))
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        clock.advance(by: 30)
        TestSupport.step(undo) { store.userEditedText("Příliš žluťoučký kůň úpěl **ďábelské** ódy, znovu.", blockID: id) }
        store.showsInspector = true
        let host = NSHostingView(rootView: DocumentWindow(store: store))
        host.frame = NSRect(x: 0, y: 0, width: 1300, height: 640)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("window-m3.png"))
    }
}
