import SwiftUI

/// Menu bar commands (SPEC §7). Every action lives in a menu so its shortcut is discoverable.
struct WritingCommands: Commands {
    @FocusedValue(\.documentStore) private var store

    var body: some Commands {
        // No printing in v1; frees ⇧⌘P for Park (SPEC §11).
        CommandGroup(replacing: .printItem) {}

        CommandGroup(replacing: .sidebar) {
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
        }

        CommandMenu("Block") {
            Button("Previous Block") { store?.focusAdjacentBlock(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.option, .command])
            Button("Next Block") { store?.focusAdjacentBlock(1) }
                .keyboardShortcut(.downArrow, modifiers: [.option, .command])

            Divider()

            Button("New Block Below") { store?.insertBlockBelowFocused() }
                .disabled(!canEdit)
            Button("Split Block at Cursor") { store?.splitFocusedBlock() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canEditFocused)
            Button("Merge with Next Block") { store?.mergeFocusedWithNext() }
                .keyboardShortcut("j", modifiers: [.shift, .command])
                .disabled(!canEditFocused || store?.canMergeWithNext != true)
            Button("Merge with Previous Block") { store?.mergeFocusedWithPrevious() }
                .disabled(!canEditFocused || store?.canMergeWithPrevious != true)

            Divider()

            Button("Move Block Up") { store?.moveFocusedBlock(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.shift, .option, .command])
                .disabled(!canEditFocused)
            Button("Move Block Down") { store?.moveFocusedBlock(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.shift, .option, .command])
                .disabled(!canEditFocused)

            Divider()

            Button("Move to Trash") { store?.trashFocusedBlock() }
                .keyboardShortcut(.delete, modifiers: [.shift, .command])
                .disabled(!canEditFocused)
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
        }
    }

    private var canCreateVersion: Bool {
        canEditFocused && store?.focusedBlock?.currentVersion.isPristineEmpty == false
    }

    private var canEdit: Bool { store.map { !$0.isReadOnly } ?? false }
    private var canEditFocused: Bool { canEdit && store?.focusedBlockID != nil }
}
