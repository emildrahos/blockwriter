import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Reviewing AI versions", .serialized)
@MainActor
struct ReviewTests {
    let original = ["Prilis zlutoucky kun", "vlastni text", "upel dabelske ody", "Rekl, ze prijde."]
    let corrected = ["Příliš žluťoučký kůň", nil, "úpěl ďábelské ódy", "Řekl, že přijde."]

    /// Three of four blocks with an AI version.
    func store(groupsByEvent: Bool = false) async throws -> (DocumentStore, UndoManager, [UUID]) {
        let (store, undo) = try await TestSupport.store(original)
        let requests = zip(store.document.blocks, corrected).compactMap { block, text in
            text.map { AIVersionRequest(block: store.document.shortID(block.id), rev: block.currentVersion.revision, text: $0) }
        }
        TestSupport.step(undo) { _ = store.addAIVersions(requests, onlyDiacritics: true) }
        return (store, undo, store.document.blocks.map(\.id))
    }

    /// Focus requests are applied by the canvas; here by hand.
    func applyFocus(_ store: DocumentStore) {
        if let target = store.focusRequest?.target { store.focusDidChange(to: target.blockID, editing: target.editing) }
    }

    @Test func goingThroughThem() async throws {
        let (store, undo, ids) = try await store()
        #expect(store.focusedBlockID == nil && FooterText.toCheck(3) == "3 AI changes to check")
        store.stepReview(by: 1); applyFocus(store)
        #expect(store.focusedBlockID == ids[0] && !store.isEditing)
        store.stepReview(by: -1); applyFocus(store)
        #expect(store.focusedBlockID == ids[3])                                          // wraps

        // Deciding moves nothing, with the keyboard or on another block in the margin.
        let request = store.focusRequest
        TestSupport.step(undo) { store.keepAIVersion() }
        TestSupport.step(undo) { store.rejectAIVersion(blockID: ids[0]) }
        #expect(store.focusRequest == request && store.blocksToReview == [ids[2]])
        #expect(store.texts == [original[0], original[1], corrected[2]!, corrected[3]!])
        store.stepReview(by: 1); applyFocus(store)
        #expect(store.focusedBlockID == ids[2])

        undo.undo()                                                                      // one step each
        #expect(store.blocksToReview == [ids[0], ids[2]] && store.texts[0] == corrected[0])
        TestSupport.step(undo) { store.keepAllAIVersions() }
        #expect(store.blocksToReview.isEmpty)
        store.stepReview(by: 1)                                                          // nothing left: nothing happens
        undo.undo()
        #expect(store.blocksToReview.count == 2)

        // The user's own block has nothing to decide.
        let before = store.document
        store.keepAIVersion(blockID: ids[1]); store.rejectAIVersion(blockID: ids[1])
        #expect(store.document == before)
    }

    /// ✓ and ✕ in the margin until decided, then the decision.
    @Test func theMarginShowsWhatIsDecided() async throws {
        let (store, undo, ids) = try await store()
        let scroll = TestSupport.canvas(for: store)
        let views = scroll.canvas.blockViews
        func titles() -> [String] { TestSupport.sync(scroll, store); return views.map(\.versionControl.title) }
        #expect(titles() == ["AI v2", "v1", "AI v2", "AI v2"])
        #expect(views.map(\.versionControl.alphaValue) == [1, 0, 1, 1])                  // without hovering
        for view in views { #expect(view.versionControl.frame.width == view.versionControl.fittingSize.width) }   // not cut off

        func click(_ i: Int, fromRight x: CGFloat) {
            let control = views[i].versionControl
            TestSupport.step(undo) { control.press(at: NSPoint(x: control.frame.width - x, y: 9), time: 0) }
        }
        let control = views[0].versionControl, width = control.frame.width
        #expect([width - 40, width - 25, width - 8].map { control.aiToolTip(at: NSPoint(x: $0, y: 9)) }
                == ["Added by an AI app, not checked yet", "Keep (⌥⌘K)", "Reject: go back to your text (⌥⌘⌫)"])
        #expect(control.toolTip == nil && views[1].versionControl.toolTip == "Versions")
        click(0, fromRight: 25)                                                           // ✓
        click(2, fromRight: 8)                                                            // ✕
        #expect(titles() == ["v2 ✓", "v1", "v1 ✕", "AI v2"])
        #expect(store.texts[0] == corrected[0] && store.texts[2] == original[2] && store.focusedBlockID == nil)
        #expect(views.map(\.versionControl.alphaValue) == [1, 0, 1, 1])

        undo.undo()
        #expect(titles() == ["v2 ✓", "v1", "AI v2", "AI v2"])
        TestSupport.step(undo) { store.switchVersion(blockID: ids[0], by: -1) }
        #expect(titles()[0] == "v1 / 2")                                                  // another version: not what was kept
        #expect(VersionMenu.make(for: ids[2], store: store)?.items.contains { $0.title == "Reject AI Version" } == true)
        #expect(VersionMenu.make(for: ids[1], store: store)?.items.contains { $0.title == "Reject AI Version" } == false)
    }

    @Test func changedWordsAreMarked() async throws {
        let (store, undo, ids) = try await store()
        let scroll = TestSupport.canvas(for: store)
        let view = scroll.canvas.blockViews[3]
        // Selected: new words marked, no reference. Edited: the original below, removed words crossed out.
        store.focusDidChange(to: ids[3], editing: false)
        TestSupport.sync(scroll, store)
        #expect(highlighted(view.textView) == ["Řekl", "že přijde"] && view.presentation.reference == nil)
        store.focusDidChange(to: ids[3], editing: true)
        TestSupport.sync(scroll, store)
        #expect(highlighted(view.textView) == ["Řekl", "že přijde"] && crossedOut(view.referenceTextView) == ["Rekl", "ze prijde"] && highlighted(view.referenceTextView).isEmpty)
        #expect(highlighted(scroll.canvas.blockViews[0].textView).isEmpty)

        // Editing keeps the marks current and decides nothing.
        TestSupport.step(undo) { store.userEditedText("Řekl, že prijde.", blockID: ids[3]) }
        TestSupport.sync(scroll, store)
        #expect(highlighted(view.textView) == ["Řekl", "že"] && crossedOut(view.referenceTextView) == ["Rekl", "ze"] && store.blocksToReview.contains(ids[3]))

        TestSupport.step(undo) { store.keepAIVersion() }
        TestSupport.sync(scroll, store)
        #expect(highlighted(view.textView).isEmpty && crossedOut(view.referenceTextView).isEmpty)
    }

    /// The previous version is readable (WCAG AA) in every theme, yet quieter than the
    /// text; the line through removed words stands out from them.
    @Test func referenceContrast() async throws {
        let (store, _, ids) = try await store()
        let scroll = TestSupport.canvas(for: store)
        store.focusDidChange(to: ids[3], editing: true)
        TestSupport.sync(scroll, store)
        let view = scroll.canvas.blockViews[3]
        let attributes = try #require(view.referenceTextView.textStorage).attributes(at: 0, effectiveRange: nil)
        let reference = try #require(attributes[.foregroundColor] as? NSColor)
        let line = try #require(attributes[.strikethroughColor] as? NSColor)

        let saved = Theme.family
        defer { Theme.family = saved }
        for family in [ThemeFamily.warm, .neutral] {
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                Theme.family = family
                try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                    for fill in [Theme.activeBlockFill, Theme.blockFill] {
                        let contrast = Self.contrast(reference, fill)
                        #expect(contrast >= 4.5, "\(family) \(name.rawValue)")
                        #expect(contrast < Self.contrast(Theme.ink, fill) && contrast < Self.contrast(line, fill))
                    }
                }
            }
        }
    }

    /// WCAG contrast ratio, in the current drawing appearance.
    private static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            guard let c = color.usingColorSpace(.sRGB) else { return .nan }
            func linear(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func newBlocks() async throws {
        let (store, undo) = try await TestSupport.store(["a", "b"])
        let a = store.document.blocks[0].id
        store.focusDidChange(to: a, editing: true)
        var ids: [UUID] = []
        TestSupport.step(undo) { ids = (try? store.addAIBlocks("x\n\ny", at: .after(store.document.shortID(a)))) ?? [] }
        #expect(store.texts == ["a", "x", "y", "b"] && store.focusedBlockID == a && store.isEditing)
        let scroll = TestSupport.canvas(for: store)
        #expect(scroll.canvas.blockViews.map(\.versionControl.title) == ["v1", "AI new", "AI new", "v1"])
        for view in scroll.canvas.blockViews { #expect(view.versionControl.frame.width == view.versionControl.fittingSize.width) }
        #expect(store.document.blocks.map(OutlineRowModel.badge) == [nil, "AI new", "AI new", nil])

        // Rejecting in the margin leaves the cursor; rejecting the selected one selects its neighbour.
        let request = store.focusRequest
        TestSupport.step(undo) { store.rejectAIVersion(blockID: ids[0]) }
        #expect(store.texts == ["a", "y", "b"] && store.document.trash.count == 1 && store.focusRequest == request)
        store.focusDidChange(to: ids[1], editing: false)
        #expect(store.reviewComparison == nil)                          // nothing to compare with
        TestSupport.step(undo) { store.rejectAIVersion() }
        #expect(store.texts == ["a", "b"] && store.focusRequest?.target == FocusTarget(blockID: store.document.blocks[1].id, selection: nil, editing: false))
        undo.undo(); undo.undo()
        #expect(store.texts == ["a", "x", "y", "b"] && store.document.trash.isEmpty)
        TestSupport.step(undo) { store.keepAIVersion(blockID: ids[0]) }
        TestSupport.sync(scroll, store)
        #expect(scroll.canvas.blockViews[1].versionControl.title == "v1 ✓")
        undo.undo(); undo.undo()
        #expect(store.texts == ["a", "b"])                              // both blocks in one step
    }

    private func crossedOut(_ view: BlockTextView) -> [String] {
        guard let storage = view.textStorage else { return [] }
        var found: [String] = []
        storage.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { found.append((storage.string as NSString).substring(with: range)) }
        }
        return found
    }

    private func highlighted(_ view: BlockTextView) -> [String] {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager else { return [] }
        var found: [String] = []
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) { _, attributes, range in
            if attributes[.backgroundColor] != nil {
                let start = content.offset(from: content.documentRange.location, to: range.location)
                let length = content.offset(from: range.location, to: range.endLocation)
                if length > 0 { found.append((view.string as NSString).substring(with: NSRange(location: start, length: length))) }
            }
            return true
        }
        return found
    }

    /// Renders the review when RENDER=1.
    @Test func renderReview() async throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let (store, undo, ids) = try await store()
        TestSupport.step(undo) { store.keepAIVersion(blockID: ids[0]) }
        TestSupport.step(undo) { _ = try? store.addAIBlocks("## Nova kapitola\n\nÚplně nový odstavec od AI.", at: .end) }
        let host = NSHostingViewFactory.make(store)
        host.frame.size = NSSize(width: 1140, height: 560)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(400))
        store.requestFocus(FocusTarget(blockID: ids[3], selection: nil, editing: true))
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("review.png"))

        let prefs = Preferences.shared, saved = prefs.themeFamily
        defer { prefs.themeFamily = saved }
        for (family, dark) in [(ThemeFamily.warm, false), (.warm, true), (.neutral, false), (.neutral, true)] {
            prefs.themeFamily = family
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try await Task.sleep(for: .milliseconds(300))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: FileManager.default.temporaryDirectory
                .appendingPathComponent("reference-\(family)-\(dark ? "dark" : "light").png"))
        }
    }
}
