import SwiftUI
import WritingCore

/// One shortcut in the hint line: keys and what they do right now.
struct ShortcutHint: Equatable, Hashable {
    var keys: String
    var label: String

    init(_ keys: String, _ label: String) {
        self.keys = keys
        self.label = label
    }
}

/// Which shortcuts to suggest (SPEC §11). Only ones that would do something in the current
/// state, the most useful first; the last one (the way out) is kept longest when space is short.
@MainActor
enum ShortcutHints {
    static func current(_ store: DocumentStore) -> [ShortcutHint] {
        if store.isReadMode { return [ShortcutHint("⌘A", "Select all"), ShortcutHint("esc", "Leave read mode")] }
        if store.isFindVisible {
            return [ShortcutHint("⌘G", "Next match"), ShortcutHint("⇧⌘G", "Previous match")]
        }

        var hints: [ShortcutHint]
        var wayOut: ShortcutHint?
        if let block = store.focusedBlock {
            hints = block.isChapter
                ? (store.isEditing ? editingTitle : selectedTitle(store))
                : (store.isEditing ? editing(block) : selected(block, store))
            wayOut = ShortcutHint("esc", store.isEditing ? "Stop editing" : "Deselect")
        } else {
            hints = [ShortcutHint("↑ ↓", "Select a block"), ShortcutHint("⌘F", "Find"), ShortcutHint("⇧⌘E", "Read mode")]
            if !store.isReadOnly { hints.insert(ShortcutHint("⇧⌘↩", "New chapter"), at: 1) }
        }
        if store.isReadOnly { hints = hints.filter { readOnlyKeys.contains($0.keys) } }

        // Modes come first: how to leave them is easy to forget.
        if store.shownChapterRange != nil { hints.insert(ShortcutHint("⌥⌘F", "Whole document"), at: 0) }
        if store.isFocusMode, !store.isReadOnly { hints.insert(ShortcutHint("⇧⌘F", "Leave focus mode"), at: 0) }
        return hints + (wayOut.map { [$0] } ?? [])
    }

    /// What still works in a document from a newer app version.
    private static let readOnlyKeys: Set<String> = ["↑ ↓", "⌥⌘↑ ↓", "⌥⌘F", "⌘F", "⇧⌘E"]

    private static func editing(_ block: Block) -> [ShortcutHint] {
        var hints = [ShortcutHint("⌘↩", "Split / new block")]
        if !block.currentVersion.isPristineEmpty { hints.append(ShortcutHint("⌥⌘N", "New version")) }
        if block.versions.count > 1 { hints.append(ShortcutHint("⌥⌘[ ]", "Versions")) }
        return hints + [ShortcutHint("⌥⌘↑ ↓", "Other block"), ShortcutHint("⌘B ⌘I", "Bold, italic"),
                        ShortcutHint("⇧⌘↩", "New chapter")]
    }

    private static func selected(_ block: Block, _ store: DocumentStore) -> [ShortcutHint] {
        var hints = [ShortcutHint("↩", "Edit"), ShortcutHint("↑ ↓", "Select")]
        if block.versions.count > 1 { hints.append(ShortcutHint("← →", "Versions")) }
        hints.append(ShortcutHint("⇧⌥⌘↑ ↓", "Move"))
        if store.canDuplicateFocusedBlock { hints.append(ShortcutHint("⌘D", "Duplicate")) }
        return hints + [ShortcutHint("⇧⌘P", store.isFocusedBlockParked ? "Unpark" : "Park"), ShortcutHint("⌫", "Trash")]
    }

    private static let editingTitle = [ShortcutHint("↩", "Go to the text"), ShortcutHint("⌥⌘↑ ↓", "Other block")]

    private static func selectedTitle(_ store: DocumentStore) -> [ShortcutHint] {
        var hints = [ShortcutHint("↩", "Edit title"), ShortcutHint("↑ ↓", "Select")]
        if store.shownChapterRange == nil {              // a chapter shown alone can't move
            hints += [ShortcutHint("⇧⌥⌘↑ ↓", "Move chapter"), ShortcutHint("⌥⌘F", "Only this chapter")]
        }
        return hints + [ShortcutHint("⌫", "Remove title")]
    }
}

/// The faint line in the bottom right corner with the shortcuts available right now.
struct ShortcutHintsView: View {
    let store: DocumentStore

    var body: some View {
        let hints = ShortcutHints.current(store)
        // As many as fit on one line; the last one always stays.
        ViewThatFits(in: .horizontal) {
            ForEach((0..<max(hints.count, 1)).reversed(), id: \.self) { count in
                line(Array(hints.dropLast().prefix(count)) + hints.suffix(1))
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 14)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: 22)
        .background(Color.paper)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Available shortcuts")
    }

    private func line(_ hints: [ShortcutHint]) -> some View {
        HStack(spacing: 14) {
            ForEach(hints, id: \.self) { hint in
                HStack(spacing: 4) {
                    Text(hint.keys).fontWeight(.medium)
                    Text(hint.label)
                }
            }
        }
        .foregroundStyle(Color.inkFaint)
        .lineLimit(1)
        .fixedSize()
    }
}
