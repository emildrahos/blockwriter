import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WritingCore

/// Menu bar commands (SPEC §7). Every action lives in a menu so its shortcut is discoverable.
struct WritingCommands: Commands {
    @FocusedValue(\.documentStore) private var store
    @Environment(\.newDocument) private var newDocument

    var body: some Commands {
        // No printing in v1; frees ⇧⌘P for Park (SPEC §11).
        CommandGroup(replacing: .appInfo) {
            Button("About Blockwriter") { AppVersion.showAboutPanel() }
        }
        CommandGroup(replacing: .printItem) {}

        // File ▸ Import… / Export ▸ (SPEC §5.14, §5.15).
        CommandGroup(replacing: .importExport) {
            Button("Import…") {
                FileTransfer.importText { document in
                    PendingImport.set(document)
                    newDocument(contentType: .blockwriterDocument)
                }
            }
            Menu("Export") {
                Button("Markdown (.md)…") { if let store { FileTransfer.export(store, as: .markdown) } }
                Button("Plain Text (.txt)…") { if let store { FileTransfer.export(store, as: .plainText) } }
            }
            .disabled(store == nil)
        }

        // Edit: standard pasteboard items, with Paste as Blocks taking the place (and
        // shortcut) of "Paste and Match Style" (SPEC §11), plus Copy Final Copy.
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                .keyboardShortcut("c")
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v")
            Button("Paste as Blocks") { store?.pasteAsBlocks() }
                .keyboardShortcut("v", modifiers: [.shift, .option, .command])
                .disabled(!canEdit)
            Button("Delete") { NSApp.sendAction(#selector(NSText.delete(_:)), to: nil, from: nil) }
            Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                .keyboardShortcut("a")
            Divider()
            Button("Copy Final Copy") { store?.copyFinalCopy() }
                .keyboardShortcut("c", modifiers: [.shift, .option, .command])
                .disabled(store == nil)
        }

        // Edit ▸ Find (SPEC §5.17). Replaces the per-text-view find, spelling and
        // substitution items (no spell check anywhere, SPEC §5.12).
        CommandGroup(replacing: .textEditing) {
            Menu("Find") {
                Button("Find…") { store?.showFind() }
                    .keyboardShortcut("f")
                Button("Find Next") { store?.findNext() }
                    .keyboardShortcut("g")
                Button("Find Previous") { store?.findPrevious() }
                    .keyboardShortcut("g", modifiers: [.shift, .command])
            }
            .disabled(store == nil || store?.isReadMode == true)
        }

        // Format: bold and italic as Markdown markers (SPEC §5.12).
        CommandGroup(replacing: .textFormatting) {
            Button("Bold") { store?.toggleEmphasis(.bold) }
                .keyboardShortcut("b")
                .disabled(store?.canToggleEmphasis != true)
            Button("Italic") { store?.toggleEmphasis(.italic) }
                .keyboardShortcut("i")
                .disabled(store?.canToggleEmphasis != true)
        }

        CommandGroup(replacing: .sidebar) {
            Button(store?.isReadMode == true ? "Exit Read Mode" : "Read Mode") { store?.toggleReadMode() }
                .keyboardShortcut("e", modifiers: [.shift, .command])
                .disabled(store == nil)
            Divider()
            Button(store?.showsSidebar == false ? "Show Sidebar" : "Hide Sidebar") {
                withAnimation(.easeInOut(duration: 0.2)) { store?.showsSidebar.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(store == nil)
            Button(store?.showsInspector == true ? "Hide Inspector" : "Show Inspector") {
                withAnimation(.easeInOut(duration: 0.2)) { store?.showsInspector.toggle() }
            }
            .keyboardShortcut("i", modifiers: [.option, .command])
            .disabled(store == nil)
            Divider()
            Button(store?.document.settings.hideAllReferences == true ? "Show All References" : "Hide All References") {
                store?.toggleHideAllReferences()
            }
            .keyboardShortcut("r", modifiers: [.shift, .option, .command])
            .disabled(!canEdit)
            Divider()
            Button(store?.isFocusMode == true ? "Exit Focus Mode" : "Focus Mode") { store?.toggleFocusMode() }
                .keyboardShortcut("f", modifiers: [.shift, .command])
                .disabled(!canEdit)
            Button(store?.shownChapterRange == nil ? "Show Only This Chapter" : "Show Whole Document") {
                store?.toggleShownChapter()
            }
            .keyboardShortcut("f", modifiers: [.option, .command])
            .disabled(store?.canToggleShownChapter != true)
            Toggle("Typewriter Scrolling", isOn: Binding(
                get: { Preferences.shared.typewriterScrolling },
                set: { Preferences.shared.typewriterScrolling = $0 }))
            Toggle("Show Markdown Markers", isOn: Binding(
                get: { Preferences.shared.showsMarkdownMarkers },
                set: { Preferences.shared.showsMarkdownMarkers = $0 }))
            Toggle("Show Available Shortcuts", isOn: Binding(
                get: { Preferences.shared.showsShortcutHints },
                set: { Preferences.shared.showsShortcutHints = $0 }))
                .keyboardShortcut("k", modifiers: [.shift, .command])
            Divider()
            Picker("Font", selection: Binding<Typeface?>(
                get: { Preferences.shared.customFontFamily == nil ? Preferences.shared.typeface : nil },
                set: { if let typeface = $0 { Preferences.shared.choose(typeface) } })) {
                ForEach(Typeface.allCases) { Text($0.displayName).tag(Optional($0)) }
                if let family = Preferences.shared.customFontFamily {
                    Divider()
                    Text(family).tag(Typeface?.none)
                }
            }
            Button("Bigger") { Preferences.shared.makeTextBigger() }
                .keyboardShortcut("+")
                .disabled(!Preferences.shared.canMakeTextBigger)
            Button("Smaller") { Preferences.shared.makeTextSmaller() }
                .keyboardShortcut("-")
                .disabled(!Preferences.shared.canMakeTextSmaller)
            Button("Actual Size") { Preferences.shared.resetTextSize() }
                .keyboardShortcut("0")
            Divider()
        }

        CommandMenu("Block") {
            Button("Previous Block") { store?.focusAdjacentBlock(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.option, .command])
            Button("Next Block") { store?.focusAdjacentBlock(1) }
                .keyboardShortcut(.downArrow, modifiers: [.option, .command])

            Divider()

            Button("New Block Below") { store?.insertBlockBelowFocused() }
                .disabled(!canEdit)
            Button("New Chapter") { store?.newChapter() }
                .keyboardShortcut(.return, modifiers: [.shift, .command])
                .disabled(!canEdit)
            Button("Duplicate Block") { store?.duplicateFocusedBlock() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!canEditFocused || store?.canDuplicateFocusedBlock != true)
            Button("Split Block at Cursor") { store?.splitFocusedBlock() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canEditFocused)
            Button("Merge with Next Block") { store?.mergeFocusedWithNext() }
                .keyboardShortcut("j", modifiers: [.shift, .command])
                .disabled(!canEditFocused || store?.canMergeWithNext != true)
            Button("Merge with Previous Block") { store?.mergeFocusedWithPrevious() }
                .disabled(!canEditFocused || store?.canMergeWithPrevious != true)

            Divider()

            Button(isChapter ? "Move Chapter Up" : "Move Block Up") { store?.moveFocusedBlock(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.shift, .option, .command])
                .disabled(!canEditFocused)
            Button(isChapter ? "Move Chapter Down" : "Move Block Down") { store?.moveFocusedBlock(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.shift, .option, .command])
                .disabled(!canEditFocused)

            Divider()

            Button(store?.isFocusedBlockParked == true ? "Unpark Block" : "Park Block") { store?.toggleParkFocusedBlock() }
                .keyboardShortcut("p", modifiers: [.shift, .command])
                .disabled(!canEditFocused || isChapter)
            Menu("Label") {
                Button("None") { store?.setLabel(nil) }
                Divider()
                ForEach(BlockLabel.allCases, id: \.self) { label in
                    Button(label.rawValue.capitalized) { store?.setLabel(label) }
                }
            }
            .disabled(!canEditFocused)

            Divider()

            // Backspace on a selected block; handled by the canvas (`keyDown`), because as a
            // menu shortcut it would take the key away from text fields.
            Button("Move to Trash") { store?.trashFocusedBlock() }
                .disabled(!canEditFocused)
            Button("Empty Trash…") { if let store { TrashUI.confirmEmpty(store) } }
                .disabled(!canEdit || store?.document.trash.isEmpty != false)
        }

        CommandMenu("Version") {
            Button("New Blank Version") { store?.newVersion(.blank) }
                .keyboardShortcut("n", modifiers: [.option, .command])
                .disabled(!canCreateVersion)
            Button("Duplicate as New Version") { store?.newVersion(.duplicate) }
                .keyboardShortcut("n", modifiers: [.shift, .option, .command])
                .disabled(!canCreateVersion)

            Divider()

            Button("Previous Version") { store?.switchFocusedVersion(by: -1) }
                .keyboardShortcut("[", modifiers: [.option, .command])
                .disabled(!canEditFocused || store?.canSwitchFocusedVersion(by: -1) != true)
            Button("Next Version") { store?.switchFocusedVersion(by: 1) }
                .keyboardShortcut("]", modifiers: [.option, .command])
                .disabled(!canEditFocused || store?.canSwitchFocusedVersion(by: 1) != true)

            Divider()

            Button(store?.focusedBlock?.showsReference == false ? "Show Reference" : "Hide Reference") {
                store?.toggleReference()
            }
            .keyboardShortcut("r", modifiers: [.option, .command])
            .disabled(!canEditFocused || (store?.focusedBlock?.versions.count ?? 0) < 2)

            Menu("Choose Reference Version") {
                if let store, let block = store.focusedBlock {
                    ReferencePicker(store: store, block: block)
                }
            }
            .disabled(!canEditFocused || (store?.focusedBlock?.versions.count ?? 0) < 2)

            Divider()

            // Checking AI versions and blocks (SPEC §11, AI access).
            Button("Next AI Change to Check") { store?.stepReview(by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                .disabled(!hasAIChangesToCheck)
            Button("Previous AI Change to Check") { store?.stepReview(by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                .disabled(!hasAIChangesToCheck)
            Button("Keep AI Change") { store?.keepAIVersion() }
                .keyboardShortcut("k", modifiers: [.option, .command])
                .disabled(!canEdit || store?.blockUnderReview == nil)
            Button("Reject AI Change") { store?.rejectAIVersion() }
                .keyboardShortcut(.delete, modifiers: [.option, .command])
                .disabled(!canEdit || store?.blockUnderReview == nil)
            Button("Keep All AI Changes") { store?.keepAllAIVersions() }
                .disabled(!canEdit || !hasAIChangesToCheck)
        }
    }

    private var hasAIChangesToCheck: Bool { store.map { !$0.isReadOnly && !$0.blocksToReview.isEmpty } ?? false }

    private var canCreateVersion: Bool {
        canEditFocused && store?.focusedBlock?.currentVersion.isPristineEmpty == false
    }

    private var isChapter: Bool { store?.isFocusedBlockChapter == true }
    private var canEdit: Bool { store.map { !$0.isReadOnly && !$0.isReadMode } ?? false }
    private var canEditFocused: Bool { canEdit && store?.focusedBlockID != nil }
}
