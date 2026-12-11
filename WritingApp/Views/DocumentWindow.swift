import SwiftUI
import WritingCore

/// The content of one document window: sidebar · canvas (inspector in M2).
/// A custom layout rather than NavigationSplitView, so the panes read as paper (SPEC §11).
struct DocumentWindow: View {
    let store: DocumentStore
    @Environment(\.undoManager) private var undoManager
    private let preferences = Preferences.shared

    static let sidebarWidth: CGFloat = 230

    var body: some View {
        VStack(spacing: 0) {
            if let version = store.newerSchemaVersion {
                ReadOnlyBanner(version: version)
            }
            HStack(spacing: 0) {
                if store.showsSidebar {
                    SidebarView(store: store)
                        .frame(width: Self.sidebarWidth)
                        .transition(.move(edge: .leading))
                    Rectangle().fill(Color.hairline).frame(width: 1)
                }
                CanvasRepresentable(store: store, style: preferences.textStyle)
            }
        }
        .background(Color.paper)
        .frame(minWidth: 620, minHeight: 420)
        .preferredColorScheme(.light)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help("Toggle Sidebar (⌃⌘S)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                BlockToolbar(store: store)
            }
        }
        .focusedSceneValue(\.documentStore, store)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { _, new in store.undoManager = new }
    }

    private func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.2)) { store.showsSidebar.toggle() }
    }
}

/// Block actions in the window toolbar (SPEC §11). Each mirrors a Block menu item;
/// toolbar buttons don't take focus, so the cursor position in the block is kept.
private struct BlockToolbar: View {
    let store: DocumentStore

    private var canEdit: Bool { !store.isReadOnly }
    private var hasFocus: Bool { canEdit && store.focusedBlockID != nil }

    var body: some View {
        Button { store.insertBlockBelowFocused() } label: {
            Label("New Block", systemImage: "plus.rectangle")
        }
        .help("New Block Below")
        .disabled(!canEdit)

        Button { store.splitFocusedBlock() } label: {
            Label("Split", systemImage: "scissors")
        }
        .help("Split Block at Cursor (⌘↩)")
        .disabled(!hasFocus)

        Button { store.mergeFocusedWithNext() } label: {
            Label("Merge", systemImage: "arrow.down.and.line.horizontal.and.arrow.up")
        }
        .help("Merge with Next Block (⇧⌘J)")
        .disabled(!hasFocus || !store.canMergeWithNext)

        Button { store.trashFocusedBlock() } label: {
            Label("Move to Trash", systemImage: "trash")
        }
        .help("Move Block to Trash (⇧⌘⌫)")
        .disabled(!hasFocus)
    }
}

private struct ReadOnlyBanner: View {
    let version: Int

    var body: some View {
        Text("This document was saved by a newer version of the app (format \(version)). It is open read-only.")
            .font(.callout)
            .foregroundStyle(Color.inkSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.paperSunken)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }
}
