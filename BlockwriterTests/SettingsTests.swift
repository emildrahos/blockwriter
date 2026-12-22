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
        var narrow = base, wide = base, extraWide = base, full = base
        narrow.blockWidth = .narrow
        wide.blockWidth = .wide
        extraWide.blockWidth = .extraWide
        full.blockWidth = .full
        #expect(narrow.columnWidth < base.columnWidth && base.columnWidth < wide.columnWidth)
        #expect(wide.columnWidth < extraWide.columnWidth && extraWide.columnWidth < full.columnWidth)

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
        // Text settings only; the theme is not part of "Restore Defaults".
        var expected = TextStyle(typeface: .sans, size: 16, showsMarkers: prefs.showsMarkdownMarkers, customFamily: "Charter")
        expected.theme = prefs.themeFamily
        expected.systemAccent = prefs.usesSystemAccent
        #expect(prefs.textStyle == expected)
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

    @Test func paletteFollowsFamilyAndAppearance() {
        let prefs = Preferences.shared
        let saved = (prefs.themeFamily, prefs.usesSystemAccent)
        defer { prefs.themeFamily = saved.0; prefs.usesSystemAccent = saved.1 }
        func resolved(_ color: NSColor, dark: Bool) -> NSColor {
            var result = color
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                result = color.usingColorSpace(.sRGB)!
            }
            return result
        }
        prefs.themeFamily = .warm
        #expect(resolved(Theme.paper, dark: false) == NSColor(hex: 0xFAF6EE).usingColorSpace(.sRGB))
        #expect(resolved(Theme.paper, dark: true) == NSColor(hex: Palette.warmDark.paper).usingColorSpace(.sRGB))
        prefs.themeFamily = .neutral
        #expect(resolved(Theme.paper, dark: false) == NSColor(hex: 0xFFFFFF).usingColorSpace(.sRGB))
        prefs.themeFamily = .warm
        prefs.usesSystemAccent = true
        #expect(resolved(Theme.accent, dark: false) == NSColor.controlAccentColor.usingColorSpace(.sRGB))
        // A theme change makes the text style differ, so the canvas restyles everything.
        let warmStyle = prefs.textStyle
        prefs.themeFamily = .neutral
        #expect(prefs.textStyle != warmStyle)
    }

    @Test func swiftUITokensFollowAThemeSwitch() {
        let prefs = Preferences.shared
        let saved = prefs.themeFamily
        defer { prefs.themeFamily = saved }
        var environment = EnvironmentValues()
        environment.colorScheme = .light
        prefs.themeFamily = .warm
        let warm = Color.paper.resolve(in: environment)
        prefs.themeFamily = .neutral
        let neutral = Color.paper.resolve(in: environment)
        #expect(warm != neutral)
        #expect(abs(neutral.red - 1) < 0.01 && abs(neutral.blue - 1) < 0.01)   // neutral paper is white
    }

    @Test func canvasReportsContentUnderTheToolbar() async throws {
        let (store, _) = try await TestSupport.store((1...40).map { "Paragraph \($0) with enough words to fill a line." })
        let scroll = TestSupport.canvas(for: store, width: 900, height: 400)
        var reports: [Bool] = []
        scroll.onScrolledUnderToolbar = { reports.append($0) }
        scroll.lastReportedUnderToolbar = nil
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 200))          // no repeat while still under
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(reports == [false, true, false])
    }

    @Test func referenceDisplayDecidesWhenThePreviousVersionShows() async throws {
        let (store, undo) = try await TestSupport.store(["First", "Second"])
        let id = store.document.blocks[0].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        let scroll = TestSupport.canvas(for: store)
        func shown(_ display: ReferenceDisplay, editing: Bool) -> Bool {
            store.focusDidChange(to: id, editing: editing)
            var state = TestSupport.state(store)
            state.referenceDisplay = display
            scroll.canvas.sync(state)
            return scroll.canvas.blockViews.first { $0.blockID == id }?.presentation.reference != nil
        }
        #expect(shown(.whileEditing, editing: true) && !shown(.whileEditing, editing: false))
        #expect(shown(.whenSelected, editing: false))
        #expect(shown(.always, editing: false))
        store.focusDidChange(to: store.document.blocks[1].id, editing: true)
        var state = TestSupport.state(store)
        state.referenceDisplay = .always
        scroll.canvas.sync(state)
        #expect(scroll.canvas.blockViews[0].presentation.reference != nil)     // not focused, still shown
        #expect(!shown(.never, editing: true))
    }

    @Test func focusDimmingSetsTheDimmedOpacity() async throws {
        let (store, undo) = try await TestSupport.store(["One", "Two"])
        store.focusDidChange(to: store.document.blocks[0].id, editing: true)
        TestSupport.step(undo) { store.toggleFocusMode() }
        let scroll = TestSupport.canvas(for: store)
        var state = TestSupport.state(store)
        state.focusDimming = .strong
        scroll.canvas.sync(state)
        let other = scroll.canvas.blockViews[1]
        #expect(other.isDimmedByFocusMode && other.focusModeAlpha == FocusDimming.strong.alpha)
        #expect(FocusDimming.subtle.alpha > FocusDimming.medium.alpha && FocusDimming.medium.alpha > FocusDimming.strong.alpha)
    }

    /// Renders the window in every theme and mode, and the Appearance tab, when RENDER=1.
    @Test func renderThemes() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let prefs = Preferences.shared
        let saved = prefs.themeFamily
        defer { prefs.themeFamily = saved }
        let (store, undo) = try await TestSupport.store([
            "The harbour was grey that morning, and the gulls had gone quiet.",
            "She counted the **boats** twice. Nobody came to the *pier*.",
            "By noon the fog had lifted from the bay.",
        ])
        let id = store.document.blocks[1].id
        store.focusDidChange(to: id, editing: true)
        TestSupport.step(undo) { store.newVersion(.duplicate) }
        TestSupport.step(undo) { store.userEditedText("She counted the **boats** twice, then a third time. Nobody came to the *pier*.", blockID: id) }
        TestSupport.step(undo) { store.setLabel(.sage, blockID: store.document.blocks[0].id) }
        for family in ThemeFamily.allCases {
            for dark in [false, true] {
                prefs.themeFamily = family
                let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingViewFactory.make(store)
                let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = appearance
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                host.layoutSubtreeIfNeeded()
                try write(host, "theme-\(family.rawValue)-\(dark ? "dark" : "light")")

                let settings = NSHostingView(rootView: AppearanceSettingsView().frame(width: 520))
                settings.frame.size = settings.fittingSize
                let settingsWindow = NSWindow(contentRect: settings.frame, styleMask: [.titled], backing: .buffered, defer: false)
                settingsWindow.appearance = appearance
                settingsWindow.contentView = settings
                settings.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                try write(settings, "settings-appearance-\(family.rawValue)-\(dark ? "dark" : "light")")
            }
        }
    }

    private func write(_ view: NSView, _ name: String) throws {
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
    }
}

/// Stand-ins for SwiftUI's window delegate.
final class PlainWindowDelegate: NSObject, NSWindowDelegate {}
final class OwnOptionsWindowDelegate: NSObject, NSWindowDelegate {
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposed.union(.autoHideDock)
    }
}

@Suite("Full screen toolbar")
@MainActor
struct FullScreenToolbarTests {
    @Test func delegateAsksToHideTheToolbar() throws {
        let window = NSWindow()
        let proposed: NSApplication.PresentationOptions = [.fullScreen, .autoHideMenuBar]
        for delegate in [PlainWindowDelegate(), OwnOptionsWindowDelegate()] as [NSObject & NSWindowDelegate] {
            FullScreenToolbarHider.install(on: type(of: delegate))
            let options = try #require(delegate.window?(window, willUseFullScreenPresentationOptions: proposed))
            #expect(options.contains(.autoHideToolbar) && options.contains(.fullScreen))
        }
        let own = OwnOptionsWindowDelegate().window(window, willUseFullScreenPresentationOptions: proposed)
        #expect(own.contains(.autoHideDock))                       // the original answer is kept
    }
}

@Suite("App version")
struct AppVersionTests {
    @Test func summaryNamesVersionBuildAndCommit() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "61", "BlockwriterCommit": "969cf7f"]
        #expect(AppVersion.summary(info: info) == "Version 1.0 (61) · commit 969cf7f")
    }

    @Test func theBuiltAppCarriesItsVersion() {
        #expect(AppVersion.version == "1.0")
        #expect(Int(AppVersion.build) != nil)
        #expect(AppVersion.commit != "?" && !AppVersion.commit.contains("$("))
    }
}

