import SwiftUI
import WritingCore

/// The outline (SPEC §4): one row per active block, then Parked and Trash.
struct SidebarView: View {
    let store: DocumentStore
    @State private var showsParked = true
    @State private var showsTrash = false
    @State private var hoveredID: UUID?

    var body: some View {
        List {
            Section {
                ForEach(store.document.blocks) { block in
                    OutlineRow(row: OutlineRowModel(block), isFocused: block.id == store.focusedBlockID)
                        .contentShape(Rectangle())
                        .onTapGesture { store.focusBlock(block.id) }
                        .onHover { inside in
                            if inside { hoveredID = block.id } else if hoveredID == block.id { hoveredID = nil }
                        }
                        .listRowBackground(rowBackground(block.id))
                        .listRowSeparator(.hidden)
                }
                .onMove { source, destination in
                    guard let index = source.first else { return }
                    store.moveBlock(store.document.blocks[index].id, toOffset: destination)
                }
            }

            Section(isExpanded: $showsParked) {
                ForEach(store.document.parked) { block in
                    OutlineRow(row: OutlineRowModel(block), isFocused: false)
                        .opacity(0.7)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } header: {
                SectionHeader(title: "Parked", count: store.document.parked.count)
            }

            Section(isExpanded: $showsTrash) {
                ForEach(store.document.trash, id: \.block.id) { item in
                    OutlineRow(row: OutlineRowModel(item.block), isFocused: false)
                        .opacity(0.55)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } header: {
                SectionHeader(title: "Trash", count: store.document.trash.count)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { Color.paperSunken.ignoresSafeArea(edges: .top) }   // up under the toolbar
        .environment(\.defaultMinListRowHeight, 30)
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

private struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        Text(count > 0 ? "\(title) (\(count))" : title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.inkSecondary)
    }
}
