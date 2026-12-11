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

    var body: some View {
        List {
            // Header as an ordinary row: no section separators or pinned header bar.
                SectionHeader(title: "Blocks", count: store.document.blocks.count, isExpanded: $showsBlocks)
                    .dropDestination(for: String.self) { items, _ in
                        drop(items, into: .active, at: store.document.blocks.count)
                        return true
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 6)
                if showsBlocks {
                    ForEach(store.document.blocks) { block in
                        blockRow(block, parked: false)
                    }
                    .dropDestination(for: String.self) { items, index in drop(items, into: .active, at: index) }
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
                        TrashRow(row: OutlineRowModel(item.block), isHovered: hoveredID == item.block.id) {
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
        .background { Color.paperSunken.ignoresSafeArea(edges: .top) }   // up under the toolbar
        .environment(\.defaultMinListRowHeight, 30)
    }

    private func blockRow(_ block: Block, parked: Bool) -> some View {
        OutlineRow(row: OutlineRowModel(block), isFocused: block.id == store.focusedBlockID)
            .opacity(parked && block.id != store.focusedBlockID ? 0.7 : 1)
            .contentShape(Rectangle())
            .onTapGesture { store.focusBlock(block.id) }
            .onHover { inside in hover(block.id, inside) }
            .draggable(block.id.uuidString)
            .listRowBackground(rowBackground(block.id))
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
    private func rowBackground(_ id: UUID) -> some View {
        let focused = id == store.focusedBlockID
        let hovered = id == hoveredID && !focused
        return RoundedRectangle(cornerRadius: 6)
            .fill(focused ? Color.white : (hovered ? Color.hairline : Color.clear))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color(nsColor: Theme.activeBlockStroke), lineWidth: 1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
    }
}

/// Value snapshot of a row so SwiftUI can skip unchanged rows cheaply.
struct OutlineRowModel: Equatable {
    var title: String
    var versionCount: Int
    /// Number of the current version, shown as a quiet badge when there are several (SPEC §4).
    var currentNumber: Int
    var label: BlockLabel?

    init(_ block: Block) {
        title = block.outlineTitle
        versionCount = block.versions.count
        currentNumber = block.currentVersion.number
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
                Text("v\(row.currentNumber)")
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
