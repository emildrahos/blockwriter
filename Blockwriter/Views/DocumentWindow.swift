import SwiftUI
import WritingCore

/// The content of one document window, laid out like Apple Notes (SPEC §11): a native
/// split view (sidebar · editing area) with an inspector column. Each column owns its
/// part of the toolbar, so buttons sit only above the column they belong to.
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

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> { Self.sidebarVisibility(store) }
    private var inspectorPresented: Binding<Bool> { Self.inspectorPresented(store) }

    static func sidebarVisibility(_ store: DocumentStore) -> Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { store.showsSidebar && !store.isFocusMode ? .all : .detailOnly },
            // Focus mode hides the columns without changing the user's choice, so they
            // come back when it ends: ignore the split view's write-back meanwhile.
            set: { if !store.isFocusMode { store.showsSidebar = $0 != .detailOnly } }
        )
    }

    static func inspectorPresented(_ store: DocumentStore) -> Binding<Bool> {
        Binding(get: { store.showsInspector && !store.isFocusMode },
                set: { if !store.isFocusMode { store.showsInspector = $0 } })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 190, ideal: Self.sidebarWidth, max: 340)
        } detail: {
            editingArea
                .inspector(isPresented: inspectorPresented) {
                    InspectorView(store: store)
                        .inspectorColumnWidth(min: 240, ideal: Self.inspectorWidth, max: 380)
                        // The panel runs up under the toolbar like the sidebar (not the page colour).
                        .background { PanelMaterial().ignoresSafeArea(.container, edges: .top) }
                }
        }
        .frame(minWidth: WindowSizeKeeper.minimumSize.width, minHeight: WindowSizeKeeper.minimumSize.height)
        .toolbar { toolbarContent }
        .background { FullScreenToolbarHider() }
        .background { SaveMonitorView(store: store) }
        .background { WindowSizeKeeper() }
        .focusedSceneValue(\.documentStore, store)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { _, new in store.undoManager = new }
    }

    private var editingArea: some View {
        VStack(spacing: 0) {
            if let version = store.newerSchemaVersion {
                ReadOnlyBanner(version: version)
            }
            ZStack {
                // The canvas stays alive under read mode, so leaving it is instant and keeps focus.
                // Text scrolls up under the toolbar (AppKit insets the content), behind `ScrollEdgeGlass`.
                CanvasRepresentable(store: store, style: preferences.textStyle)
                    .ignoresSafeArea(.container, edges: .top)
                    .opacity(store.isReadMode ? 0 : 1)
                    .allowsHitTesting(!store.isReadMode)
                if store.isReadMode {
                    ReadModeRepresentable(store: store, style: preferences.textStyle)
                        .ignoresSafeArea(.container, edges: .top)
                }
            }
            // Frosted paper over the text that scrolls under the toolbar (SPEC §11).
            .overlay {
                GeometryReader { proxy in
                    // Invisible at the top of the document; fades in once content scrolls under.
                    ScrollEdgeGlass(toolbarHeight: proxy.safeAreaInsets.top)
                        .ignoresSafeArea(.container, edges: .top)
                        .opacity(store.contentIsUnderToolbar ? 1 : 0)
                        .animation(.easeInOut(duration: 0.18), value: store.contentIsUnderToolbar)
                }
                .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                if store.isFindVisible && !store.isReadMode {
                    FindBar(store: store)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if store.isReviewBarVisible {
                    ReviewBar(store: store)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // Below the peeking side panels, so those cover it.
            .overlay(alignment: .bottomTrailing) {
                if preferences.showsShortcutHints {
                    ShortcutHintsPanel(store: store)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .leading) {
                if focusMode && store.showsSidebar {
                    EdgePeek(isShown: $peekSidebar, edge: .leading) {
                        SidebarView(store: store)
                            .frame(width: Self.sidebarWidth)
                            .background(Color.paperSunken)
                            .overlay(alignment: .trailing) { PanelEdge() }
                    }
                }
            }
            .overlay(alignment: .trailing) {
                if focusMode && store.showsInspector {
                    EdgePeek(isShown: $peekInspector, edge: .trailing) {
                        InspectorView(store: store)
                            .frame(width: Self.inspectorWidth)
                            .background(Color.paperSunken)
                            .overlay(alignment: .leading) { PanelEdge() }
                    }
                }
            }
            if !focusMode {
                FooterView(store: store)
            }
        }
        // Paper runs up under the toolbar, like Notes' page (no white title-bar band).
        .background { Color.paper.ignoresSafeArea() }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .animation(.easeInOut(duration: 0.2), value: focusMode)
        .animation(.easeOut(duration: 0.15), value: store.isFindVisible)
        .animation(.easeOut(duration: 0.15), value: store.isReviewBarVisible)
        .animation(.easeOut(duration: 0.15), value: preferences.showsShortcutHints)
    }

    /// Notes-style grouped toolbar over the editing area: block actions · versions · view.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        let canEdit = !store.isReadOnly && !store.isReadMode
        let hasFocus = canEdit && store.focusedBlockID != nil
        ToolbarItemGroup(placement: .primaryAction) {
            Button { store.insertBlockBelowFocused() } label: { Label("New Block", systemImage: "plus.rectangle") }
                .help("New Block Below")
                .disabled(!canEdit)
            Button { store.newChapter() } label: { Label("New Chapter", systemImage: "bookmark") }
                .help("New Chapter (⇧⌘↩)")
                .disabled(!canEdit)
            Button { store.splitFocusedBlock() } label: { Label("Split", systemImage: "scissors") }
                .help("Split Block at Cursor (⌘↩)")
                .disabled(!hasFocus)
            Button { store.mergeFocusedWithNext() } label: {
                Label("Merge", systemImage: "arrow.down.and.line.horizontal.and.arrow.up")
            }
            .help("Merge with Next Block (⇧⌘J)")
            .disabled(!hasFocus || !store.canMergeWithNext)
            Button { store.trashFocusedBlock() } label: { Label("Move to Trash", systemImage: "trash") }
                .help("Move Block to Trash (⌫ when the block is selected)")
                .disabled(!hasFocus)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            VersionToolbarMenu(store: store)
                .disabled(store.isReadMode)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { store.isFocusMode }, set: { _ in store.toggleFocusMode() })) {
                Label("Focus Mode", systemImage: "scope")
            }
            .help("Focus Mode (⇧⌘F)")
            .disabled(store.isReadOnly)
            Toggle(isOn: Binding(get: { store.isReadMode }, set: { _ in store.toggleReadMode() })) {
                Label("Read Mode", systemImage: "book")
            }
            .help("Read Mode (⇧⌘E)")
            Toggle(isOn: Binding(get: { store.showsInspector }, set: { store.showsInspector = $0 })) {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Inspector (⌥⌘I)")
        }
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

/// Frosted glass tinted with the paper colour: covers the toolbar strip, then fades out
/// over `fade` points below it. The system material blurs the text scrolling beneath.
struct ScrollEdgeGlass: View {
    let toolbarHeight: CGFloat
    static let fade: CGFloat = 22

    var body: some View {
        let total = toolbarHeight + Self.fade
        VStack(spacing: 0) {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.paper.opacity(0.78)
            }
            .frame(height: total)
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: toolbarHeight / max(total, 1)),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The sidebar's own material (vibrant, behind the window), for the inspector panel so it
/// matches the sidebar and runs up under the toolbar.
struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// In full screen the toolbar lives in a separate strip over the top of the content, so the
/// panels would seem to stop below it. Instead it hides with the menu bar and the panels and
/// page use the whole screen; pointing at the top edge brings both back (SPEC §11).
///
/// AppKit only accepts `.autoHideToolbar` from the window delegate's
/// `window(_:willUseFullScreenPresentationOptions:)`, and SwiftUI owns the delegate: we add
/// (or wrap) that one method on the delegate's class and re-set the delegate so AppKit
/// notices it. The delegate object itself is untouched.
struct FullScreenToolbarHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if !patch() {
                // SwiftUI may set the window's delegate just after adding the content.
                DispatchQueue.main.async { [weak self] in _ = self?.patch() }
            }
        }

        private func patch() -> Bool {
            guard let window, let delegate = window.delegate as? NSObject else { return false }
            FullScreenToolbarHider.install(on: type(of: delegate))
            window.delegate = window.delegate      // AppKit caches which delegate methods exist
            return true
        }
    }

    private static var patchedClasses: Set<ObjectIdentifier> = []

    static func install(on cls: AnyClass) {
        guard patchedClasses.insert(ObjectIdentifier(cls)).inserted else { return }
        let selector = #selector(NSWindowDelegate.window(_:willUseFullScreenPresentationOptions:))
        let extra = NSApplication.PresentationOptions([.autoHideMenuBar, .autoHideToolbar]).rawValue
        typealias Implementation = @convention(c) (AnyObject, Selector, NSWindow, UInt) -> UInt
        if let method = class_getInstanceMethod(cls, selector) {
            let original = unsafeBitCast(method_getImplementation(method), to: Implementation.self)
            let block: @convention(block) (AnyObject, NSWindow, UInt) -> UInt = { object, window, proposed in
                original(object, selector, window, proposed) | extra
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        } else {
            let block: @convention(block) (AnyObject, NSWindow, UInt) -> UInt = { _, _, proposed in
                proposed | extra
            }
            class_addMethod(cls, selector, imp_implementationWithBlock(block), "Q@:@Q")
        }
    }
}
