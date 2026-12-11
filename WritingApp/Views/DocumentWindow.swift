import SwiftUI
import WritingCore

/// The content of one document window: sidebar · canvas (inspector in M2).
/// A custom layout rather than NavigationSplitView, so the panes read as paper (SPEC §11).
struct DocumentWindow: View {
    let store: DocumentStore
    @Environment(\.undoManager) private var undoManager
    private let preferences = Preferences.shared
    /// Focus mode: side panels hidden, shown while the pointer is at the window edge.
    @State private var peekSidebar = false
    @State private var peekInspector = false

    private var focusMode: Bool { store.isFocusMode }

    static let sidebarWidth: CGFloat = 230
    static let inspectorWidth: CGFloat = 260

    var body: some View {
        VStack(spacing: 0) {
            if let version = store.newerSchemaVersion {
                ReadOnlyBanner(version: version)
            }
            HStack(spacing: 0) {
                if store.showsSidebar && !focusMode {
                    // The hairline belongs to the panel, so it slides with it (no stray line mid-animation).
                    SidebarView(store: store)
                        .frame(width: Self.sidebarWidth)
                        .overlay(alignment: .trailing) { PanelEdge() }
                        .transition(.move(edge: .leading))
                }
                ZStack {
                    // The canvas stays alive under read mode, so leaving it is instant and keeps focus.
                    CanvasRepresentable(store: store, style: preferences.textStyle)
                        .opacity(store.isReadMode ? 0 : 1)
                        .allowsHitTesting(!store.isReadMode)
                    if store.isReadMode {
                        ReadModeRepresentable(store: store, style: preferences.textStyle)
                    }
                }
                .overlay(alignment: .top) {
                    if store.isFindVisible && !store.isReadMode {
                        FindBar(store: store)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .leading) {
                    if focusMode && store.showsSidebar {
                        EdgePeek(isShown: $peekSidebar, edge: .leading) {
                            SidebarView(store: store)
                                .frame(width: Self.sidebarWidth)
                                .overlay(alignment: .trailing) { PanelEdge() }
                        }
                    }
                }
                .overlay(alignment: .trailing) {
                    if focusMode && store.showsInspector {
                        EdgePeek(isShown: $peekInspector, edge: .trailing) {
                            InspectorView(store: store)
                                .frame(width: Self.inspectorWidth)
                                .overlay(alignment: .leading) { PanelEdge() }
                        }
                    }
                }
                if store.showsInspector && !focusMode {
                    InspectorView(store: store)
                        .frame(width: Self.inspectorWidth)
                        .overlay(alignment: .leading) { PanelEdge() }
                        .transition(.move(edge: .trailing))
                }
            }
            if !focusMode {
                FooterView(store: store)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: focusMode)
        .animation(.easeOut(duration: 0.15), value: store.isFindVisible)
        .background(Color.paper)
        .frame(minWidth: 620, minHeight: 420)
        // No toolbar backdrop: the sidebar and inspector colours reach the top of the window.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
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
                    .disabled(store.isReadMode)
            }
            ToolbarItem(placement: .primaryAction) {
                VersionToolbarMenu(store: store)
                    .disabled(store.isReadMode)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding(get: { store.isFocusMode }, set: { _ in store.toggleFocusMode() })) {
                    Label("Focus Mode", systemImage: "scope")
                }
                .help("Focus Mode (⇧⌘F)")
                .disabled(store.isReadOnly)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding(get: { store.isReadMode }, set: { _ in store.toggleReadMode() })) {
                    Label("Read Mode", systemImage: "book")
                }
                .help("Read Mode (⇧⌘E)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { store.showsInspector.toggle() }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle Inspector (⌥⌘I)")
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

/// Version actions for the focused block (SPEC §5.2), mirroring the Version menu.
private struct VersionToolbarMenu: View {
    let store: DocumentStore

    private var block: Block? { store.isReadOnly ? nil : store.focusedBlock }

    var body: some View {
        Menu {
            Button("New Blank Version") { store.newVersion(.blank) }
                .disabled(block?.currentVersion.isPristineEmpty != false)
            Button("Duplicate as New Version") { store.newVersion(.duplicate) }
                .disabled(block?.currentVersion.isPristineEmpty != false)
            Divider()
            Button("Previous Version") { store.switchFocusedVersion(by: -1) }
                .disabled(block == nil || !store.canSwitchFocusedVersion(by: -1))
            Button("Next Version") { store.switchFocusedVersion(by: 1) }
                .disabled(block == nil || !store.canSwitchFocusedVersion(by: 1))
        } label: {
            Label("Versions", systemImage: "square.stack")
        }
        .help("Versions")
        .disabled(block == nil)
    }
}

/// Focus mode (SPEC §5.16): a thin hot zone at the window edge; while the pointer is
/// there (or over the panel it reveals) the panel floats over the canvas.
private struct EdgePeek<Panel: View>: View {
    @Binding var isShown: Bool
    let edge: HorizontalEdge
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        Group {
            if isShown {
                panel()
                    .shadow(color: .black.opacity(0.08), radius: 10)
                    .transition(.move(edge: edge == .leading ? .leading : .trailing))
                    .onHover { inside in if !inside { withAnimation(.easeInOut(duration: 0.2)) { isShown = false } } }
            } else {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { withAnimation(.easeInOut(duration: 0.2)) { isShown = true } } }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The 1 pt divider on a side panel's inner edge, running up under the toolbar.
private struct PanelEdge: View {
    var body: some View {
        Rectangle().fill(Color.hairline).frame(width: 1)
            .ignoresSafeArea(edges: .top)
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
