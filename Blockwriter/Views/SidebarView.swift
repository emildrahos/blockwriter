import AppKit
import SwiftUI
import WritingCore

/// The outline (SPEC §4): one row per active block, then Parked and Trash.
struct SidebarView: View {
    let store: DocumentStore
    @State private var showsBlocks = true
    @State private var showsParked = true
    @State private var showsTrash = SidebarView.trashInitiallyOpen
    /// Test hook for renders; the Trash starts closed in the app.
    static var trashInitiallyOpen = false
    @State private var hoveredID: UUID?
    /// Chapters closed in the outline (window state, not saved).
    @State private var collapsedChapters: Set<UUID> = []

    var body: some View {
        List {
            // Header as an ordinary row: no section separators or pinned header bar.
                SectionHeader(title: "Blocks", count: store.document.blocks.count { !$0.isChapter }, isExpanded: $showsBlocks)
                    .dropDestination(for: String.self) { items, _ in
                        drop(items, into: .active, at: store.document.blocks.count)
                        return true
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 6)
                if showsBlocks {
                    let outline = Outline(store.document.blocks, collapsed: collapsedChapters)
                    ForEach(outline.rows) { row in
                        if row.block.isChapter {
                            chapterRow(row)
                        } else {
                            blockRow(row.block, parked: false, indented: row.isInChapter)
                        }
                    }
                    .dropDestination(for: String.self) { items, index in
                        drop(items, into: .active, at: outline.documentIndex(forRow: index))
                    }
                }

            // Header as an ordinary row: no section separators or pinned header bar.
                SectionHeader(title: "Parked", count: store.document.parked.count, isExpanded: $showsParked)
                    .dropDestination(for: String.self) { items, _ in
                        drop(items, into: .parked, at: store.document.parked.count)
                        return true
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 6)
                if showsParked {
                    ForEach(store.document.parked) { block in
                        blockRow(block, parked: true)
                    }
                    .dropDestination(for: String.self) { items, index in drop(items, into: .parked, at: index) }
                    if store.document.parked.isEmpty {
                        Text("Drag blocks here to park them")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.inkFaint)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .padding(.leading, 14)
                            .contentShape(Rectangle())
                            .dropDestination(for: String.self) { items, _ in
                                drop(items, into: .parked, at: 0)
                                return true
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

            // Header as an ordinary row: no section separators or pinned header bar.
                SectionHeader(title: "Trash", count: store.document.trash.count, isExpanded: $showsTrash)
                    .contextMenu {
                        Button("Empty Trash…") { TrashUI.confirmEmpty(store) }
                            .disabled(store.document.trash.isEmpty || store.isReadOnly)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 6)
                if showsTrash {
                    ForEach(store.document.trash, id: \.block.id) { item in
                        TrashRow(row: OutlineRowModel(item.block, title: store.outlineTitle(item.block)), isHovered: hoveredID == item.block.id) {
                            store.restoreFromTrash(item.block.id)
                        }
                        .onHover { inside in hover(item.block.id, inside) }
                        .contextMenu {
                            Button("Restore") { store.restoreFromTrash(item.block.id) }
                                .disabled(store.isReadOnly)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    if !store.document.trash.isEmpty && !store.isReadOnly {
                        Button {
                            TrashUI.confirmEmpty(store)
                        } label: {
                            Label("Empty Trash…", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .help("Permanently delete everything in the Trash")
                        .padding(.top, 6)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    if store.document.trash.isEmpty {
                        Text("Nothing in the Trash")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.inkFaint)
                            .padding(.leading, 14)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 30)
    }

    private func chapterRow(_ row: Outline.Row) -> some View {
        let id = row.block.id
        let isCollapsed = collapsedChapters.contains(id)
        // A closed chapter stands in for the focused block inside it.
        let holdsFocus = isCollapsed && store.focusedBlockID.map(row.hiddenIDs.contains) == true
        let version = row.block.currentVersion
        return ChapterRow(title: store.outlineTitle(row.block), count: row.chapterCount, label: row.block.label,
                          version: row.block.versions.count > 1 ? (version.needsReview ? "AI v" : "v") + "\(version.number)" : nil,
                          isCollapsed: isCollapsed, isHovered: hoveredID == id,
                          isShownAlone: store.shownChapterID == id, showAlone: { store.toggleShownChapter(id) }) {
            withAnimation(.easeInOut(duration: 0.18)) { _ = collapsedChapters.formSymmetricDifference([id]) }
        }
        .contentShape(Rectangle())
        .onTapGesture { store.focusBlock(id) }
        .onHover { inside in hover(id, inside) }
        .draggable(id.uuidString)
        .listRowBackground(rowBackground(id, focused: holdsFocus || id == store.focusedBlockID))
        .listRowSeparator(.hidden)
        .padding(.top, 4)
    }

    private func blockRow(_ block: Block, parked: Bool, indented: Bool = false) -> some View {
        OutlineRow(row: OutlineRowModel(block, title: store.outlineTitle(block)), isFocused: block.id == store.focusedBlockID)
            .padding(.leading, indented ? 14 : 0)
            .opacity(parked && block.id != store.focusedBlockID ? 0.7 : 1)
            .contentShape(Rectangle())
            .onTapGesture { store.focusBlock(block.id) }
            .onHover { inside in hover(block.id, inside) }
            .draggable(block.id.uuidString)
            .listRowBackground(rowBackground(block.id, focused: block.id == store.focusedBlockID))
            .listRowSeparator(.hidden)
    }

    private func hover(_ id: UUID, _ inside: Bool) {
        if inside { hoveredID = id } else if hoveredID == id { hoveredID = nil }
    }

    /// Reorder within a section, or park/unpark across sections (SPEC §5.4, §5.6).
    private func drop(_ items: [String], into list: BlockList, at index: Int) {
        guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return }
        store.moveBlock(id, to: list, at: index)
    }

    /// Focused row: white with a light outline, like the active block on the canvas.
    /// Hovered row: a soft darker tint.
    private func rowBackground(_ id: UUID, focused: Bool) -> some View {
        let hovered = id == hoveredID && !focused
        return RoundedRectangle(cornerRadius: 6)
            .fill(focused ? Color.activeBlockFill : (hovered ? Color.hairline : Color.clear))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.activeBlockStroke, lineWidth: 1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
    }
}

/// The visible rows of the active blocks: chapters with their blocks, closed ones without.
struct Outline {
    struct Row: Identifiable {
        var block: Block
        /// Index in the document's active blocks.
        var index: Int
        var isInChapter = false
        /// For a heading: how many blocks its chapter has, and the ones hidden while it is closed.
        var chapterCount = 0
        var hiddenIDs: Set<UUID> = []
        var id: UUID { block.id }
    }

    private(set) var rows: [Row] = []
    private let blockCount: Int

    init(_ blocks: [Block], collapsed: Set<UUID>) {
        blockCount = blocks.count
        var heading: Int?                        // row of the current chapter
        for (index, block) in blocks.enumerated() {
            if block.isChapter {
                heading = rows.count
                rows.append(Row(block: block, index: index))
                continue
            }
            if let heading {
                rows[heading].chapterCount += 1
                if collapsed.contains(rows[heading].id) {
                    rows[heading].hiddenIDs.insert(block.id)
                    continue
                }
            }
            rows.append(Row(block: block, index: index, isInChapter: heading != nil))
        }
    }

    /// Dropping before a visible row = before its block; so below a closed chapter's
    /// heading = at the end of that chapter.
    func documentIndex(forRow row: Int) -> Int {
        rows.indices.contains(row) ? rows[row].index : blockCount
    }
}

/// A chapter in the outline: chevron, title, number of blocks.
private struct ChapterRow: View {
    let title: String
    let count: Int
    let label: BlockLabel?
    /// The title's current version, when it has several.
    let version: String?
    let isCollapsed: Bool
    let isHovered: Bool
    let isShownAlone: Bool
    let showAlone: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: 14, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Show the chapter's blocks" : "Hide the chapter's blocks")
            Text(title.isEmpty ? "Untitled chapter" : title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(title.isEmpty ? Color.inkFaint : Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            if let label {
                Circle().fill(Color(nsColor: Theme.label(label))).frame(width: 6, height: 6)
            }
            Spacer(minLength: 4)
            if isHovered || isShownAlone {
                Button(action: showAlone) {
                    Image(systemName: isShownAlone ? "eye.fill" : "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(isShownAlone ? Color.accent : Color.inkSecondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isShownAlone ? "Show the whole document (⌥⌘F)" : "Show only this chapter (⌥⌘F)")
            }
            if let version {
                Text(version)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.inkFaint)
                    .help("Version of the title")
            }
            Text("\(count)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.inkFaint)
        }
    }
}

/// Value snapshot of a row so SwiftUI can skip unchanged rows cheaply.
struct OutlineRowModel: Equatable {
    var title: String
    var versionCount: Int
    /// Number of the current version, shown as a quiet badge when there are several (SPEC §4).
    var currentNumber: Int
    /// The current version was added by an AI app and isn't checked yet.
    var isAI: Bool
    var label: BlockLabel?

    init(_ block: Block, title: String) {
        self.title = title
        versionCount = block.versions.count
        currentNumber = block.currentVersion.number
        isAI = block.currentVersion.needsReview
        label = block.label
    }
}

private struct OutlineRow: View, Equatable {
    let row: OutlineRowModel
    let isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(row.label.map { Color(nsColor: Theme.label($0)) } ?? .clear)
                .frame(width: 6, height: 6)
            Text(row.title.isEmpty ? "Empty block" : row.title)
                .font(.system(size: 13))
                .foregroundStyle(row.title.isEmpty ? Color.inkFaint : (isFocused ? Color.ink : Color.inkSecondary))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if row.versionCount > 1 {
                Text(row.isAI ? "AI v\(row.currentNumber)" : "v\(row.currentNumber)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.inkFaint)
            }
        }
        .padding(.leading, 4)
    }
}

/// A section title that opens and closes its section, with the item count and an
/// optional trailing accessory.
private struct SectionHeader<Accessory: View>: View {
    let title: String
    let count: Int
    @Binding var isExpanded: Bool
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 10)
                    Text(title)
                    if count > 0 {
                        Text("\(count)")
                            .foregroundStyle(Color.inkFaint)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(title)" : "Expand \(title)")
            accessory()
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color.inkSecondary)
        .padding(.vertical, 2)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(title: String, count: Int, isExpanded: Binding<Bool>) {
        self.init(title: title, count: count, isExpanded: isExpanded) { EmptyView() }
    }
}

/// A trashed block: dimmed, with a Restore button on hover.
private struct TrashRow: View {
    let row: OutlineRowModel
    let isHovered: Bool
    let restore: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            OutlineRow(row: row, isFocused: false)
                .opacity(0.55)
            if isHovered {
                Button(action: restore) {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.inkSecondary)
                .help("Restore")
            }
        }
    }
}

/// The confirmation before the only destructive action in the app (SPEC §5.7).
@MainActor
enum TrashUI {
    static func confirmEmpty(_ store: DocumentStore) {
        let count = store.document.trash.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Permanently delete 1 block in the Trash?" : "Permanently delete \(count) blocks in the Trash?"
        alert.informativeText = "All their versions are deleted too. This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { store.emptyTrash() }
        }
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window, completionHandler: handle) }
        else { handle(alert.runModal()) }
    }
}
