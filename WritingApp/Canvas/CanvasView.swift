import AppKit
import SwiftUI
import WritingCore

/// The writing canvas: an AppKit scroll view with one `BlockView` per block,
/// stacked in a centred column. Positions are recomputed cheaply on each
/// height change; text is only re-measured for the block that changed.
final class CanvasScrollView: NSScrollView {
    let canvas = CanvasDocumentView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = Theme.paper
        contentView.drawsBackground = false
        documentView = canvas
        canvas.autoresizingMask = [.width]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func tile() {
        super.tile()
        canvas.relayout()
    }
}

/// The values the canvas mirrors from the store on every update.
struct CanvasState {
    var blocks: [Block]
    var focusedBlockID: UUID?
    var isEditing: Bool
    var focusRequest: FocusRequest?
    var style: TextStyle
    var editable: Bool
    var hideAllReferences: Bool = false
}

final class CanvasDocumentView: NSView, BlockViewDelegate {
    weak var store: DocumentStore?

    private(set) var blockViews: [BlockView] = []
    private var viewsByID: [UUID: BlockView] = [:]
    private var style = Preferences.shared.textStyle
    private var editable = true
    private var focusedBlockID: UUID?
    private var lastFocusToken: UUID?
    private var didInitialFocus = false

    private let dropIndicator = NSView()
    private var dropIndex: Int?
    private let plusButton = NSButton()
    private var plusIndex: Int?
    private var hoverArea: NSTrackingArea?

    static let minSideMargin: CGFloat = 24
    static let blockSpacing: CGFloat = 14
    static let topMargin: CGFloat = 48
    static let bottomMargin: CGFloat = 160

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.writingBlock])

        dropIndicator.wantsLayer = true
        dropIndicator.layer?.backgroundColor = Theme.accent.cgColor
        dropIndicator.layer?.cornerRadius = 1
        dropIndicator.isHidden = true
        addSubview(dropIndicator)

        plusButton.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "New block here")
        plusButton.isBordered = false
        plusButton.contentTintColor = Theme.inkFaint
        plusButton.toolTip = "New block"
        plusButton.target = self
        plusButton.action = #selector(plusPressed)
        plusButton.refusesFirstResponder = true
        plusButton.isHidden = true
        addSubview(plusButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        Theme.paper.setFill()
        dirtyRect.fill()
    }

    // MARK: - Sync with the model

    func sync(_ state: CanvasState) {
        let oldOrder = blockViews.map(\.blockID)
        var remaining = viewsByID
        var ordered: [BlockView] = []
        ordered.reserveCapacity(state.blocks.count)
        for block in state.blocks {
            // The reference shows only while the block is being edited (SPEC §11).
            let editingThis = state.isEditing && block.id == state.focusedBlockID
            let presentation = BlockPresentation(block: block, hideAllReferences: state.hideAllReferences || !editingThis)
            if let view = remaining.removeValue(forKey: block.id) {
                view.setPresentation(presentation)
                ordered.append(view)
            } else {
                let view = BlockView(blockID: block.id, presentation: presentation, style: state.style, editable: state.editable)
                view.delegate = self
                addSubview(view, positioned: .below, relativeTo: dropIndicator)
                viewsByID[block.id] = view
                ordered.append(view)
            }
        }
        for (id, view) in remaining {
            view.removeFromSuperview()
            viewsByID[id] = nil
        }
        blockViews = ordered

        if state.style != style || state.editable != editable {
            for view in blockViews {
                view.setStyle(state.style)
                view.setEditable(state.editable)
            }
            style = state.style
            editable = state.editable
        }

        focusedBlockID = state.focusedBlockID
        for view in blockViews {
            view.focusState = view.blockID == state.focusedBlockID ? (state.isEditing ? .editing : .selected) : .none
        }

        // Reordering animates; insertions and removals snap.
        let newOrder = ordered.map(\.blockID)
        let reordered = oldOrder.count == newOrder.count && oldOrder != newOrder && Set(oldOrder) == Set(newOrder)
        relayout(animated: reordered)

        if let request = state.focusRequest, request.token != lastFocusToken {
            lastFocusToken = request.token
            // Apply after the current SwiftUI update has finished.
            DispatchQueue.main.async { [weak self] in self?.apply(request) }
        } else {
            focusLastBlockIfNeeded()
        }
    }

    // MARK: - Layout

    private var columnWidth: CGFloat {
        guard let scrollView = enclosingScrollView else { return style.columnWidth }
        let width = scrollView.contentSize.width
        let available = width - 2 * Self.minSideMargin - BlockView.width(forColumn: 0)
        return max(120, min(style.columnWidth, available))
    }

    func relayout(animated: Bool = false) {
        guard let scrollView = enclosingScrollView else { return }
        let width = scrollView.contentSize.width
        let column = columnWidth
        let blockWidth = BlockView.width(forColumn: column)
        // Centre the text column; the gutter hangs into the left margin.
        let x = ((width - column) / 2 - BlockView.horizontalPadding - BlockView.gutter).rounded()

        var y = Self.topMargin
        var frames: [(BlockView, NSRect)] = []
        for view in blockViews {
            let height = view.layout(columnWidth: column)
            frames.append((view, NSRect(x: x, y: y, width: blockWidth, height: height)))
            y += height + Self.blockSpacing
        }
        let total = max(y + Self.bottomMargin, scrollView.contentSize.height)
        let size = NSSize(width: width, height: total)
        if frame.size != size { setFrameSize(size) }

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.3, 1)  // soft, no overshoot
                for (view, frame) in frames where view.frame != frame { view.animator().frame = frame }
            }
        } else {
            for (view, frame) in frames where view.frame != frame { view.frame = frame }
        }
    }

    // MARK: - Focus

    private func apply(_ request: FocusRequest) {
        guard let window, let view = viewsByID[request.target.blockID] else { return }
        relayout()
        if request.target.editing {
            let length = view.textLength
            let selection = request.target.selection.map {
                NSRange(location: min($0.location, length), length: min($0.length, length - min($0.location, length)))
            } ?? NSRange(location: length, length: 0)
            if window.firstResponder !== view.textView {
                window.makeFirstResponder(view.textView)
            }
            view.textView.setSelectedRange(selection)
            store?.focusDidChange(to: view.blockID, editing: true)
            store?.selection = selection
            if request.reveal { reveal(view, caret: true) }
        } else {
            window.makeFirstResponder(self)
            store?.focusDidChange(to: view.blockID, editing: false)
            if request.reveal { reveal(view, caret: false) }
        }
    }

    private func reveal(_ view: BlockView, caret: Bool) {
        if caret {
            view.textView.scrollRangeToVisible(view.textView.selectedRange())
        }
        let visible = visibleRect
        let target = view.frame.insetBy(dx: 0, dy: -24)
        if target.height <= visible.height {
            scrollToVisible(target)
        } else if !caret {
            scrollToVisible(NSRect(x: target.minX, y: target.minY, width: target.width, height: visible.height))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusLastBlockIfNeeded()
    }

    /// On open, the cursor goes to the end of the last block, ready to continue writing.
    private func focusLastBlockIfNeeded() {
        guard !didInitialFocus, window != nil, let last = blockViews.last else { return }
        didInitialFocus = true
        let request = FocusRequest(target: FocusTarget(blockID: last.blockID, selection: nil), reveal: true)
        DispatchQueue.main.async { [weak self] in self?.apply(request) }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let id = focusedBlockID { store?.focusDidChange(to: id, editing: false) }
        return ok
    }

    /// Keys while a block is selected but not being edited.
    override func keyDown(with event: NSEvent) {
        guard let store else { return super.keyDown(with: event) }
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        switch (event.keyCode, plain) {
        case (36, true), (76, true): store.enterEditing()             // Return / Enter
        case (126, true): store.focusAdjacentBlock(-1, editing: false) // ↑
        case (125, true): store.focusAdjacentBlock(1, editing: false)  // ↓
        case (123, true): store.switchFocusedVersion(by: -1)           // ←: previous version
        case (124, true): store.switchFocusedVersion(by: 1)            // →: next version
        case (53, true): break                                          // Esc: already out of editing
        default: super.keyDown(with: event)
        }
    }

    /// A click outside every block clears the focus: no block is edited or selected (SPEC §11).
    override func mouseDown(with event: NSEvent) {
        clearFocus()
    }

    func clearFocus() {
        focusedBlockID = nil                      // before becoming first responder, which reports focus
        window?.makeFirstResponder(self)
        store?.focusDidChange(to: nil, editing: false)
        for view in blockViews { view.focusState = .none }
    }

    // MARK: - BlockViewDelegate

    func blockTextDidChange(_ block: BlockView) {
        store?.userEditedText(block.lastText, blockID: block.blockID)
    }

    func blockSelectionDidChange(_ block: BlockView) {
        guard block.blockID == focusedBlockID || block.textView.window?.firstResponder === block.textView else { return }
        store?.selection = block.textView.selectedRange()
    }

    func blockDidBeginEditing(_ block: BlockView) {
        store?.selection = block.textView.selectedRange()
        store?.focusDidChange(to: block.blockID, editing: true)
    }

    func blockHeightDidChange(_ block: BlockView) {
        relayout()
    }

    func blockRequestsSplit(_ block: BlockView, at offset: Int?) {
        if block.textView.window?.firstResponder === block.textView {
            store?.selection = block.textView.selectedRange()
            store?.focusDidChange(to: block.blockID, editing: true)
        }
        store?.split(blockID: block.blockID, at: offset)
    }

    func blockRequestsFocus(_ block: BlockView) {
        apply(FocusRequest(target: FocusTarget(blockID: block.blockID, selection: nil), reveal: false))
    }

    func blockRequestsLeaveEditing(_ block: BlockView) {
        store?.leaveEditing()
    }

    func blockRequestsVersionStep(_ block: BlockView, by delta: Int) {
        syncFocus(from: block)
        store?.switchVersion(blockID: block.blockID, by: delta)
    }

    func blockVersionMenu(_ block: BlockView) -> NSMenu? {
        guard let store else { return nil }
        syncFocus(from: block)
        return VersionMenu.make(for: block.blockID, store: store)
    }

    /// Before acting on a block from its controls, make sure the store knows the cursor position.
    private func syncFocus(from block: BlockView) {
        if block.textView.window?.firstResponder === block.textView {
            store?.selection = block.textView.selectedRange()
            store?.focusDidChange(to: block.blockID, editing: true)
        }
    }

    // MARK: - "+" between blocks (SPEC §5.1)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updatePlusButton(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        plusIndex = nil
        plusButton.isHidden = true
    }

    /// The insertion index for a point in a gap between blocks (or just after the last one).
    private func gapIndex(at point: NSPoint) -> Int? {
        guard editable, !blockViews.isEmpty else { return nil }
        let slack: CGFloat = 5
        for i in 1..<max(blockViews.count, 1) where i < blockViews.count {
            let top = blockViews[i - 1].frame.maxY - slack
            let bottom = blockViews[i].frame.minY + slack
            if point.y >= top && point.y <= bottom { return i }
        }
        let lastBottom = blockViews[blockViews.count - 1].frame.maxY
        if point.y >= lastBottom - slack && point.y <= lastBottom + 36 { return blockViews.count }
        return nil
    }

    private func updatePlusButton(at point: NSPoint) {
        guard let index = gapIndex(at: point), let first = blockViews.first else {
            plusIndex = nil
            plusButton.isHidden = true
            return
        }
        plusIndex = index
        let y = index < blockViews.count
            ? blockViews[index].frame.minY - Self.blockSpacing / 2
            : blockViews[index - 1].frame.maxY + Self.blockSpacing / 2 + 4
        plusButton.frame = NSRect(x: first.frame.minX + 6, y: y - 10, width: 20, height: 20)
        plusButton.isHidden = false
    }

    @objc private func plusPressed() {
        guard let index = plusIndex else { return }
        plusButton.isHidden = true
        store?.insertBlock(at: index)
    }

    // MARK: - Drag and drop reordering (SPEC §5.4)

    private func dropIndex(for sender: NSDraggingInfo) -> Int {
        let point = convert(sender.draggingLocation, from: nil)
        return blockViews.firstIndex { point.y < $0.frame.midY } ?? blockViews.count
    }

    private func showDropIndicator(at index: Int) {
        guard let first = blockViews.first else { return }
        let y: CGFloat
        if index < blockViews.count {
            y = blockViews[index].frame.minY - Self.blockSpacing / 2
        } else {
            y = blockViews[blockViews.count - 1].frame.maxY + Self.blockSpacing / 2
        }
        let area = first.blockArea
        dropIndicator.frame = NSRect(x: first.frame.minX + area.minX, y: y - 1, width: area.width, height: 2)
        dropIndicator.isHidden = false
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard editable, sender.draggingPasteboard.string(forType: .writingBlock) != nil else { return [] }
        let index = dropIndex(for: sender)
        dropIndex = index
        showDropIndicator(at: index)
        autoscroll(with: NSApp.currentEvent ?? NSEvent())
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropIndicator.isHidden = true
        dropIndex = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropIndicator.isHidden = true
        guard let string = sender.draggingPasteboard.string(forType: .writingBlock),
              let id = UUID(uuidString: string), let index = dropIndex else { return false }
        dropIndex = nil
        store?.moveBlock(id, toOffset: index)
        return true
    }
}

/// SwiftUI bridge for the canvas.
struct CanvasRepresentable: NSViewRepresentable {
    let store: DocumentStore
    let style: TextStyle

    func makeNSView(context: Context) -> CanvasScrollView {
        let view = CanvasScrollView(frame: .zero)
        view.canvas.store = store
        return view
    }

    func updateNSView(_ view: CanvasScrollView, context: Context) {
        view.canvas.sync(CanvasState(
            blocks: store.document.blocks,
            focusedBlockID: store.focusedBlockID,
            isEditing: store.isEditing,
            focusRequest: store.focusRequest,
            style: style,
            editable: !store.isReadOnly,
            hideAllReferences: store.document.settings.hideAllReferences
        ))
    }
}
