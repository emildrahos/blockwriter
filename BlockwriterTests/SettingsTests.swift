import AppKit
import SwiftUI
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Settings: text")
@MainActor
struct SettingsTests {
    let base = TextStyle(typeface: .sans, size: 15)

    @Test func defaultsMatchTheOriginalLook() {
        #expect(base.lineHeight == 23)                          // 1.5 × 15, rounded
        #expect(base.font.fontDescriptor.object(forKey: .traits) != nil)
        var regular = base
        regular.weight = .regular
        #expect(regular.font.pointSize == 15)
        #expect(regular.font != base.font)                     // light vs regular body
    }

    @Test func lineSpacingChangesLineHeight() {
        var style = base
        style.lineSpacing = .compact
        let compact = style.lineHeight
        style.lineSpacing = .airy
        #expect(compact < base.lineHeight && base.lineHeight < style.lineHeight)
    }

    @Test func blockWidthChangesTheColumn() {
        var narrow = base, wide = base, full = base
        narrow.blockWidth = .narrow
        wide.blockWidth = .wide
        full.blockWidth = .full
        #expect(narrow.columnWidth < base.columnWidth && base.columnWidth < wide.columnWidth)

        // Full width: the canvas clamps the column to the window.
        let store = DocumentStore(clock: ManualClock())
        let scroll = TestSupport.canvas(for: store, width: 1400)
        TestSupport.sync(scroll, store, style: wide)
        let wideWidth = scroll.canvas.blockViews[0].frame.width
        TestSupport.sync(scroll, store, style: full)
        let fullWidth = scroll.canvas.blockViews[0].frame.width
        #expect(fullWidth > wideWidth && fullWidth <= 1400)
    }

    @Test func customFamilyIsUsedAndFallsBackWhenMissing() {
        var style = base
        style.customFamily = "Georgia"
        #expect(style.font.familyName == "Georgia")
        #expect(style.boldFont.familyName == "Georgia")
        #expect(style.italicFont.fontDescriptor.symbolicTraits.contains(.italic))
        style.customFamily = "No Such Font Family"
        #expect(style.font.familyName == base.font.familyName)
    }

    @Test func choosingABuiltInClearsTheCustomFamily() {
        let prefs = Preferences.shared
        let saved = (prefs.typeface, prefs.customFontFamily, prefs.textSize, prefs.bodyWeight, prefs.lineSpacing, prefs.blockWidth)
        defer {
            prefs.typeface = saved.0; prefs.customFontFamily = saved.1; prefs.textSize = saved.2
            prefs.bodyWeight = saved.3; prefs.lineSpacing = saved.4; prefs.blockWidth = saved.5
        }
        prefs.customFontFamily = "Georgia"
        #expect(prefs.textStyle.customFamily == "Georgia")
        #expect(prefs.fontDisplayName == "Georgia")
        prefs.choose(.serif)
        #expect(prefs.customFontFamily == nil && prefs.typeface == .serif)
        prefs.lineSpacing = .airy
        prefs.blockWidth = .full
        prefs.resetTextSettings()
        #expect(prefs.textStyle == TextStyle(typeface: .sans, size: Preferences.defaultTextSize))
    }

    /// Renders the Settings window's Text tab when RENDER=1.
    @Test func renderSettings() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        for (name, view) in [("settings-text", AnyView(TextSettingsView().frame(width: 520))),
                             ("settings-editor", AnyView(EditorSettingsView().frame(width: 520)))] {
            let host = NSHostingView(rootView: view.preferredColorScheme(.light))
            host.frame.size = host.fittingSize
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
        }
    }
}
