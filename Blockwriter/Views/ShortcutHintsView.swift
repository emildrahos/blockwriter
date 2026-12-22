import SwiftUI
import WritingCore

/// One shortcut in the panel: keys and what they do right now.
struct ShortcutHint: Equatable, Hashable {
    var keys: String
    var label: String

    init(_ keys: String, _ label: String) {
        self.keys = keys
        self.label = label
    }
}

/// Which shortcuts to suggest (SPEC §11). Only ones that would do something in the current
/// state, the most useful first, the way out (esc) last.
@MainActor
enum ShortcutHints {
    /// Always the panel's last line.
    static let hidePanel = ShortcutHint("⇧⌘K", "Hide this panel")

    static func current(_ store: DocumentStore) -> [ShortcutHint] {
        if store.isReadMode { return [ShortcutHint("⌘A", "Select all"), ShortcutHint("esc", "Leave read mode")] }
        if store.isFindVisible {
            return [ShortcutHint("⌘G", "Next match"), ShortcutHint("⇧⌘G", "Previous match")]
        }

        var hints: [ShortcutHint]
        var wayOut: ShortcutHint?
        if let block = store.focusedBlock {
            hints = block.isChapter
                ? (store.isEditing ? editingTitle(block) : selectedTitle(block, store))
                : (store.isEditing ? editing(block) : selected(block, store))
            wayOut = ShortcutHint("esc", store.isEditing ? "Stop editing" : "Deselect")
        } else {
            hints = [ShortcutHint("↑ ↓", "Select a block"), ShortcutHint("⌘F", "Find"), ShortcutHint("⇧⌘E", "Read mode")]
            if !store.isReadOnly { hints.insert(ShortcutHint("⇧⌘↩", "New chapter"), at: 1) }
        }
        if !store.blocksToReview.isEmpty { hints.insert(ShortcutHint("⌥⌘← →", "AI versions"), at: 0) }
        if store.blockUnderReview != nil {
            hints.insert(contentsOf: [ShortcutHint("⌥⌘K", "Keep AI version"), ShortcutHint("⌥⌘⌫", "Reject AI version")], at: 0)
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
        if block.versions.count > 1 { hints.append(ShortcutHint("⌘← →", "Versions")) }
        hints.append(ShortcutHint("⌘↑ ↓", "Move"))
        if store.canDuplicateFocusedBlock { hints.append(ShortcutHint("⌘D", "Duplicate")) }
        return hints + [ShortcutHint("⇧⌘P", store.isFocusedBlockParked ? "Unpark" : "Park"), ShortcutHint("⌫", "Trash")]
    }

    private static func editingTitle(_ block: Block) -> [ShortcutHint] {
        var hints = [ShortcutHint("↩", "Go to the text")]
        if !block.currentVersion.isPristineEmpty { hints.append(ShortcutHint("⌥⌘N", "New version")) }
        if block.versions.count > 1 { hints.append(ShortcutHint("⌥⌘[ ]", "Versions")) }
        return hints + [ShortcutHint("⌥⌘↑ ↓", "Other block")]
    }

    private static func selectedTitle(_ block: Block, _ store: DocumentStore) -> [ShortcutHint] {
        var hints = [ShortcutHint("↩", "Edit title"), ShortcutHint("↑ ↓", "Select")]
        if block.versions.count > 1 { hints.append(ShortcutHint("⌘← →", "Versions")) }
        if store.shownChapterRange == nil {              // a chapter shown alone can't move
            hints += [ShortcutHint("⌘↑ ↓", "Move chapter"), ShortcutHint("⌥⌘F", "Only this chapter")]
        }
        return hints + [ShortcutHint("⌫", "Remove title")]
    }
}

/// The floating panel in the bottom right corner of the page with the shortcuts available
/// right now, one per line. Only informs: clicks and scrolling go through to the page.
struct ShortcutHintsPanel: View {
    let store: DocumentStore

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            ForEach(ShortcutHints.current(store), id: \.self) { row($0) }
            Rectangle().fill(Color.hairline).frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)
                .padding(.vertical, 2)
            row(ShortcutHints.hidePanel)
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.paperRaised))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .padding(16)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Available shortcuts")
    }

    private func row(_ hint: ShortcutHint) -> some View {
        GridRow {
            Text(hint.keys)
                .fontWeight(.medium)
                .foregroundStyle(Color.inkSecondary)
                .gridColumnAlignment(.trailing)
            Text(hint.label)
                .foregroundStyle(Color.inkFaint)
        }
    }
}
