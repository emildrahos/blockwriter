import AppKit
import SwiftUI
import WritingCore

/// The writing canvas: an AppKit scroll view with one `BlockView` per block,
/// stacked in a centred column. Positions are recomputed cheaply on each
/// height change; text is only re-measured for the block that changed.
final class CanvasScrollView: NSScrollView, ReportsScrollUnderToolbar {
    let canvas = CanvasDocumentView()
    let chapterTitle = FloatingChapterTitle()
    var onScrolledUnderToolbar: ((Bool) -> Void)?
    var lastReportedUnderToolbar: Bool?

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        reportScrollUnderToolbar()
    }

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
        addSubview(chapterTitle)
        chapterTitle.onClick = { [weak self] in self?.canvas.scrollToShownChapterStart() }
        // Also fires on every step of an animated scroll, unlike `reflectScrolledClipView`.
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsDidChange),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func clipBoundsDidChange(_ notification: Notification) { canvas.updateFloatingTitle() }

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
    /// The Parked shelf (SPEC §4): shown below the active blocks, behind a divider.
    var parked: [Block] = []
    var showsParked: Bool = true
    /// Focus mode (SPEC §5.16): every block but the focused one dimmed.
    var focusMode: Bool = false
    /// Typewriter scrolling: the cursor line stays vertically centred.
    var typewriter: Bool = false
    var referenceDisplay: ReferenceDisplay = .whileEditing
    var focusDimming: FocusDimming = .medium
    /// Find (SPEC §5.17): live matches, the current one, and a one-shot scroll request.
    var findMatches: [FindMatch] = []
    var findCurrent: FindMatch?
    var findReveal: FindReveal?
    /// The AI version being checked (SPEC §11): its original shows below, differing words are marked.
    var review: ReviewComparison?
    var reviewReveal: MoveReveal?
    /// One-shot: scroll along with a block that just moved.
    var moveReveal: MoveReveal?
    /// Set while only one chapter is shown: `blocks` are that chapter's, starting at
    /// `firstIndex` in the document.
    var shownChapterID: UUID?
    var firstIndex = 0
}

final class CanvasDocumentView: NSView, BlockViewDelegate {
    weak var store: DocumentStore?

    /// Every block view on the canvas: active blocks, then parked ones (when the shelf is open).
    private(set) var blockViews: [BlockView] = []
    /// How many of `blockViews` are active (the rest are parked).
    private(set) var activeCount = 0
    var activeViews: ArraySlice<BlockView> { blockViews[..<activeCount] }
    var parkedViews: ArraySlice<BlockView> { blockViews[activeCount...] }
    let shelfHeader = ShelfHeaderView()
    private var viewsByID: [UUID: BlockView] = [:]
    private var style = Preferences.shared.textStyle
    private var editable = true
    private var focusedBlockID: UUID?
    private var lastFocusToken: UUID?
    private var lastMoveRevealToken: UUID?
    private var didInitialFocus = false
    private var startedEmpty = false
    private var startedAtLoad = 0

    /// Document index of the first active view (not 0 while one chapter is shown).
    private var firstIndex = 0
    private var showsOneChapter = false
    /// Below the last block while one chapter is shown.
    let wholeDocumentButton = NSButton(title: "Show Whole Document", target: nil, action: nil)

    private let dropIndicator = NSView()
    private var dropTargetValue: (list: BlockList, index: Int)?
    private let plusButton = NSButton()
    private var plusIndex: Int?
    private var hoverArea: NSTrackingArea?

    static let minSideMargin: CGFloat = 24
    static let blockSpacing: CGFloat = 14
    static let topMargin: CGFloat = 48
    static let bottomMargin: CGFloat = 160
    static let shelfGap: CGFloat = 28
    /// Extra space above a chapter heading.
    static let chapterGap: CGFloat = 30
    /// Left margin kept free for the floating chapter title in documents with chapters.
    static let chapterTitleMargin: CGFloat = 136
    static let chapterTitleMaxWidth: CGFloat = 190
    /// Distance of the floating title from the toolbar (clear of `ScrollEdgeGlass`).
    static let chapterTitleTop: CGFloat = 28

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Layer colours don't follow dynamic colours by themselves: resolve them again
    /// after a light/dark or theme change.
    func updateThemeColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dropIndicator.layer?.backgroundColor = Theme.accent.cgColor
        }
        wholeDocumentButton.contentTintColor = Theme.inkSecondary
        needsDisplay = true
        shelfHeader.needsDisplay = true
        (enclosingScrollView as? CanvasScrollView)?.chapterTitle.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateThemeColors()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.writingBlock])

        dropIndicator.wantsLayer = true
        dropIndicator.layer?.cornerRadius = 1
        dropIndicator.isHidden = true
        addSubview(dropIndicator)
        updateThemeColors()

        plusButton.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "New block here")
        plusButton.isBordered = false
        plusButton.contentTintColor = Theme.inkFaint
        plusButton.toolTip = "New block"
        plusButton.target = self
        plusButton.action = #selector(plusPressed)
        plusButton.refusesFirstResponder = true
        plusButton.isHidden = true
        addSubview(plusButton)

        shelfHeader.isHidden = true
        shelfHeader.onToggle = { [weak self] in self?.store?.showsParkedShelf.toggle() }
        addSubview(shelfHeader)

        wholeDocumentButton.isBordered = false
        wholeDocumentButton.font = .systemFont(ofSize: 12)
        wholeDocumentButton.refusesFirstResponder = true
        wholeDocumentButton.target = self
        wholeDocumentButton.action = #selector(showWholeDocument)
        wholeDocumentButton.isHidden = true
        addSubview(wholeDocumentButton)
    }

    @objc private func showWholeDocument() { store?.toggleShownChapter() }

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
        ordered.reserveCapacity(state.blocks.count + state.parked.count)
        let shownParked = state.showsParked ? state.parked : []
        for (block, isParked) in state.blocks.map({ ($0, false) }) + shownParked.map({ ($0, true) }) {
            // By default the reference shows only while the block is being edited (SPEC §11).
            let focusedThis = block.id == state.focusedBlockID
            let shown = state.referenceDisplay.shows(focused: focusedThis, editing: focusedThis && state.isEditing)
            let presentation = BlockPresentation(block: block, hideAllReferences: state.hideAllReferences || !shown,
                                                 comparedWith: state.review?.blockID == block.id ? state.review?.base : nil)
            let view: BlockView
            if let existing = remaining.removeValue(forKey: block.id) {
                view = existing
                view.setPresentation(presentation)
            } else {
                view = BlockView(blockID: block.id, presentation: presentation, style: state.style, editable: state.editable)
                view.delegate = self
                addSubview(view, positioned: .below, relativeTo: dropIndicator)
                viewsByID[block.id] = view
            }
            view.isParked = isParked
            view.isShownAlone = block.id == state.shownChapterID
            ordered.append(view)
        }
        activeCount = state.blocks.count
        firstIndex = state.firstIndex
        showsOneChapter = state.shownChapterID != nil
        wholeDocumentButton.isHidden = !showsOneChapter
        shelfHeader.update(count: state.parked.count, expanded: state.showsParked)
        shelfHeader.isHidden = state.parked.isEmpty
        for (id, view) in remaining {
            view.removeFromSuperview()
            viewsByID[id] = nil
        }
        blockViews = ordered

        if state.style != style || state.editable != editable {
            for view in blockViews {
                view.setStyle(state.style)
                view.setEditable(state.editable)
                view.needsDisplay = true
            }
            updateThemeColors()
            style = state.style
            editable = state.editable
        }

        focusedBlockID = state.focusedBlockID
        let dimOthers = state.focusMode && state.focusedBlockID != nil
        for view in blockViews {
            view.focusState = view.blockID == state.focusedBlockID ? (state.isEditing ? .editing : .selected) : .none
            // The block holding the current find match stays readable too.
            view.isDimmedByFocusMode = dimOthers && view.blockID != state.focusedBlockID
                && view.blockID != state.findCurrent?.blockID
        }
        for view in blockViews { view.focusModeAlpha = state.focusDimming.alpha }
        shelfHeader.alphaValue = dimOthers ? state.focusDimming.alpha : 1
        wholeDocumentButton.alphaValue = shelfHeader.alphaValue
        (enclosingScrollView as? CanvasScrollView)?.chapterTitle.dimming = shelfHeader.alphaValue
        focusMode = state.focusMode
        if focusMode { plusButton.isHidden = true }

        // Find highlights.
        var highlights: [UUID: [NSRange]] = [:]
        for match in state.findMatches { highlights[match.blockID, default: []].append(match.range) }
        if let review = state.review { highlights[review.blockID] = review.diff.new }   // never together with find
        for view in blockViews {
            view.setReferenceHighlights(state.review?.blockID == view.blockID ? state.review!.diff.old : [])
            let current = state.findCurrent?.blockID == view.blockID ? state.findCurrent?.range : nil
            view.setFindHighlights(highlights[view.blockID] ?? [], current: current)
        }
        if let reveal = state.findReveal, reveal.token != lastFindRevealToken {
            lastFindRevealToken = reveal.token
            DispatchQueue.main.async { [weak self] in self?.reveal(reveal.match) }
        }

        if state.typewriter != typewriter {
            typewriter = state.typewriter
            relayout()
            if typewriter { centerCaret() }
        }

        // Reordering animates; insertions and removals snap.
        let newOrder = ordered.map(\.blockID)
        let reordered = oldOrder.count == newOrder.count && oldOrder != newOrder && Set(oldOrder) == Set(newOrder)
        relayout(animated: reordered)
        if let reveal = state.moveReveal, reveal.token != lastMoveRevealToken {
            lastMoveRevealToken = reveal.token
            if let view = viewsByID[reveal.blockID] { follow(view) }
        }

        // Only once the comparison is part of the block: it makes the block taller.
        if let reveal = state.reviewReveal, reveal.token != lastReviewRevealToken, state.review?.blockID == reveal.blockID {
            lastReviewRevealToken = reveal.token
            DispatchQueue.main.async { [weak self] in self?.revealForReview(reveal.blockID) }
        }

        if let request = state.focusRequest, request.token != lastFocusToken {
            lastFocusToken = request.token
            // Apply after the current SwiftUI update has finished.
            DispatchQueue.main.async { [weak self] in self?.apply(request) }
        } else {
            applyInitialFocusIfNeeded()
        }
    }

    // MARK: - Layout

    private var columnWidth: CGFloat {
        guard let scrollView = enclosingScrollView else { return style.columnWidth }
        let width = scrollView.contentSize.width
        let available = width - leftMargin - Self.minSideMargin - BlockView.width(forColumn: 0)
        return max(120, min(style.columnWidth, available))
    }

    /// The least space left of the blocks.
    private var leftMargin: CGFloat {
        activeViews.contains(where: \.isChapter) ? Self.chapterTitleMargin : Self.minSideMargin
    }

    func relayout(animated: Bool = false) {
        guard let scrollView = enclosingScrollView else { return }
        let width = scrollView.contentSize.width
        let column = columnWidth
        let blockWidth = BlockView.width(forColumn: column)
        // Centre the text column; the gutter hangs into the left margin.
        // A narrow window moves it off centre to keep room for the floating chapter title.
        let centred = ((width - column) / 2 - BlockView.horizontalPadding - BlockView.gutter).rounded()
        let x = leftMargin == Self.chapterTitleMargin ? max(centred, leftMargin) : centred

        // Typewriter scrolling needs room to centre the first and last lines.
        let typewriterInset = typewriter ? max(0, scrollView.contentSize.height / 2 - style.lineHeight) : 0
        var y = max(Self.topMargin, typewriterInset)
        var frames: [(BlockView, NSRect)] = []
        for (i, view) in blockViews.enumerated() {
            if i == activeCount { y = layoutShelfHeader(at: y, x: x, width: blockWidth) }
            if view.isChapter, i > 0 { y += Self.chapterGap }
            let height = view.layout(columnWidth: column)
            frames.append((view, NSRect(x: x, y: y, width: blockWidth, height: height)))
            y += height + Self.blockSpacing
        }
        if blockViews.count == activeCount { y = layoutShelfHeader(at: y, x: x, width: blockWidth) }
        if showsOneChapter {
            let size = wholeDocumentButton.fittingSize
            wholeDocumentButton.frame = NSRect(x: (x + BlockView.gutter + BlockView.horizontalPadding + (column - size.width) / 2).rounded(),
                                               y: y + 12, width: size.width, height: size.height)
            y += 12 + size.height
        }
        let total = max(y + max(Self.bottomMargin, typewriterInset), scrollView.contentSize.height)
        let size = NSSize(width: width, height: total)
        if frame.size != size { setFrameSize(size) }

        for (view, frame) in frames { view.targetFrame = frame }
        if animated, isOnScreen {
            animateMove {
                for (view, frame) in frames where view.frame != frame { view.animator().frame = frame }
            }
        } else {
            for (view, frame) in frames where view.frame != frame { view.frame = frame }
        }
        refreshHover()
        updateFloatingTitle()
    }

    // MARK: - Floating chapter title (SPEC §11)

    /// The chapter at the top of the window whose heading has scrolled away, with its last view.
    private func chapterAtTop(_ top: CGFloat) -> (heading: BlockView, last: BlockView)? {
        var found: (heading: BlockView, last: BlockView)?
        for view in activeViews {
            if view.isChapter {
                if view.targetFrame.maxY > top { break }
                found = (view, view)
            } else {
                found?.last = view
            }
        }
        return found
    }

    /// Keeps the title at the top of the left margin, until the chapter's last block pushes it out.
    func updateFloatingTitle() {
        guard let scrollView = enclosingScrollView as? CanvasScrollView else { return }
        let label = scrollView.chapterTitle
        let clip = scrollView.contentView.bounds
        let top = clip.minY + scrollView.contentInsets.top
        guard let (heading, last) = chapterAtTop(top), heading !== last else { return label.hide() }
        let title = MarkdownScanner.stripMarkers(heading.lastText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return label.hide() }
        let right = heading.targetFrame.minX - 2
        let size = FloatingChapterTitle.size(of: title, width: min(Self.chapterTitleMaxWidth, right - 14))
        let y = min(top + Self.chapterTitleTop, last.targetFrame.maxY - size.height)
        guard y + size.height > clip.minY else { return label.hide() }
        label.show(title, frame: scrollView.convert(NSRect(x: right - size.width, y: y, width: size.width, height: size.height), from: self))
    }

    /// Click on the floating title: back to the chapter's heading. The cursor stays where it is.
    func scrollToShownChapterStart() {
        guard let scrollView = enclosingScrollView else { return }
        let top = scrollView.contentView.bounds.minY + scrollView.contentInsets.top
        guard let heading = chapterAtTop(top)?.heading else { return }
        scroll(toOriginY: heading.targetFrame.minY - Self.chapterTitleTop - scrollView.contentInsets.top)
    }

    /// Off screen (tests, minimised) there is nothing to animate; changes apply at once.
    private var isOnScreen: Bool { window?.isVisible == true }

    /// The shared motion of a reorder: blocks and the scroll that follows them move together.
    private func animateMove(_ changes: () -> Void, completion: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.3, 1)  // soft, no overshoot
            changes()
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    /// Scrolls just enough to keep a moved block in view, using where it will end up (its
    /// frame may still be animating). A block taller than the window follows its cursor
    /// line, else its top.
    private func follow(_ view: BlockView) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        let insets = scrollView.contentInsets               // the toolbar covers the top strip
        let frame = view.targetFrame
        let caret = window?.firstResponder === view.textView
            ? view.textView.rect(for: view.textView.selectedRange())
                .map { view.convert($0, from: view.textView).offsetBy(dx: frame.minX, dy: frame.minY) }
            : nil
        let height = clip.bounds.height - insets.top - insets.bottom
        let top = clip.bounds.minY + insets.top

        var origin = clip.bounds.minY
        if typewriter, let caret {
            origin = caret.midY - clip.bounds.height / 2
        } else {
            var target = frame.insetBy(dx: 0, dy: -24)
            if target.height > height {
                target = caret?.insetBy(dx: 0, dy: -24)
                    ?? NSRect(x: target.minX, y: target.minY, width: target.width, height: height)
            }
            if target.minY < top {
                origin = target.minY - insets.top
            } else if target.maxY > top + height {
                origin = target.maxY - height - insets.top
            }
        }
        scroll(toOriginY: origin)
    }

    /// Scrolls the clip view (clamped to the document), animated when on screen.
    private func scroll(toOriginY y: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        let insets = scrollView.contentInsets
        let maxY = max(-insets.top, frame.height - clip.bounds.height + insets.bottom)
        let origin = min(max(-insets.top, y.rounded()), maxY)
        guard abs(origin - clip.bounds.minY) >= 1 else { return }
        let point = NSPoint(x: clip.bounds.minX, y: origin)
        if isOnScreen {
            animateMove {
                clip.animator().setBoundsOrigin(point)
            } completion: { [weak scrollView] in
                // The scroller and the toolbar glass catch up with the final position.
                scrollView.map { $0.reflectScrolledClipView($0.contentView) }
            }
        } else {
            clip.setBoundsOrigin(point)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    /// Places the "Parked" divider (if there are parked blocks); returns the next y.
    private func layoutShelfHeader(at y: CGFloat, x: CGFloat, width: CGFloat) -> CGFloat {
        guard !shelfHeader.isHidden else { return y }
        let top = y + Self.shelfGap
        let area = NSRect(x: x + BlockView.gutter, y: top,
                          width: width - BlockView.gutter - BlockView.trailingGutter, height: ShelfHeaderView.height)
        if shelfHeader.frame != area { shelfHeader.frame = area }
        return area.maxY + Self.blockSpacing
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
        applyInitialFocusIfNeeded()
    }

    /// On open: a document with text starts at the top with nothing selected; an empty one
    /// has the cursor in its block, ready to write (SPEC §11).
    private func applyInitialFocusIfNeeded() {
        guard window != nil, let first = activeViews.first else { return }
        // An empty document may only have been waiting for its file: decide again once that is in.
        let loads = store?.loadCount ?? 0
        guard !didInitialFocus || (startedEmpty && loads != startedAtLoad) else { return }
        didInitialFocus = true
        let isEmpty = activeViews.count == 1 && first.lastText.isEmpty
        startedEmpty = isEmpty
        startedAtLoad = loads
        let request = FocusRequest(target: FocusTarget(blockID: first.blockID, selection: nil), reveal: true)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if isEmpty {
                self.apply(request)
            } else if self.store?.focusRequest == nil {
                // Also when a block has the focus: AppKit gives a new window's first text view
                // the keyboard by itself.
                self.startAtTop()
            }
        }
    }

    private func startAtTop() {
        clearFocus()                              // also takes the keyboard, so ↓ selects the first block
        guard let scroll = enclosingScrollView else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let id = focusedBlockID { store?.focusDidChange(to: id, editing: false) }
        return ok
    }

    /// Keys while a block is selected but not being edited.
    override func keyDown(with event: NSEvent) {
        guard let store else { return super.keyDown(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, !store.isReadMode {
            switch event.keyCode {
            case 123: return store.switchFocusedVersion(by: -1)        // ⌘←: previous version
            case 124: return store.switchFocusedVersion(by: 1)         // ⌘→: next version
            case 126: return store.moveFocusedBlock(by: -1)            // ⌘↑: move up
            case 125: return store.moveFocusedBlock(by: 1)             // ⌘↓: move down
            default: break
            }
        }
        let plain = modifiers.isEmpty
        switch (event.keyCode, plain) {
        case (36, true), (76, true): store.enterEditing()             // Return / Enter
        case (126, true): store.focusAdjacentBlock(-1, editing: false) // ↑
        case (125, true): store.focusAdjacentBlock(1, editing: false)  // ↓
        case (51, true):                                               // Backspace: to the Trash
            // One block per key press: holding the key must not empty the document.
            if !event.isARepeat, !store.isReadMode { store.trashFocusedBlock() }
        case (53, true): clearFocus()                                   // Esc again: no block focused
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
        if typewriter {
            // After the edit's re-measure and relayout.
            DispatchQueue.main.async { [weak self] in self?.centerCaret() }
        }
    }

    // MARK: - Typewriter scrolling & find (SPEC §5.16, §5.17)

    private var typewriter = false
    private var focusMode = false
    private var lastFindRevealToken: UUID?

    /// Scrolls so the line with the cursor sits in the middle of the visible area.
    func centerCaret() {
        guard typewriter, let window, let textView = window.firstResponder as? BlockTextView,
              textView.isDescendant(of: self),
              let rect = textView.rect(for: textView.selectedRange()),
              let clip = enclosingScrollView?.contentView else { return }
        let caret = convert(rect, from: textView)
        let visible = clip.bounds
        let originY = (caret.midY - visible.height / 2).rounded()
        let maxY = max(0, frame.height - visible.height)
        let target = min(max(0, originY), maxY)
        guard abs(target - visible.origin.y) >= 1 else { return }
        clip.setBoundsOrigin(NSPoint(x: visible.origin.x, y: target))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    private var lastReviewRevealToken: UUID?
    /// Room for the review bar at the top.
    private static let reviewBarSpace: CGFloat = 64

    /// Brings the whole block into view, below the review bar; of a very tall one the top.
    private func revealForReview(_ blockID: UUID) {
        guard let view = viewsByID[blockID], let scroll = enclosingScrollView else { return }
        relayout()
        let clip = scroll.contentView
        let top = scroll.contentInsets.top + Self.reviewBarSpace
        let room = clip.bounds.height - top - 24
        guard view.frame.minY < clip.bounds.minY + top || view.frame.maxY > clip.bounds.maxY - 24 else { return }
        let wanted = view.frame.minY - top - max(0, (room - view.frame.height) / 2)
        let maxY = max(-scroll.contentInsets.top, frame.height - clip.bounds.height)
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: min(max(-scroll.contentInsets.top, wanted.rounded()), maxY)))
        scroll.reflectScrolledClipView(clip)
    }

    /// Scrolls a find match into view, roughly centred.
    private func reveal(_ match: FindMatch) {
        guard let view = viewsByID[match.blockID], let clip = enclosingScrollView?.contentView else { return }
        relayout()
        let rect = view.textView.rect(for: match.range).map { convert($0, from: view.textView) } ?? view.frame
        let visible = clip.bounds
        guard !visible.insetBy(dx: 0, dy: 40).contains(rect) else { return }
        let maxY = max(0, frame.height - visible.height)
        let target = min(max(0, (rect.midY - visible.height / 2).rounded()), maxY)
        clip.setBoundsOrigin(NSPoint(x: visible.origin.x, y: target))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    func blockDidBeginEditing(_ block: BlockView) {
        store?.selection = block.textView.selectedRange()
        store?.focusDidChange(to: block.blockID, editing: true)
    }

    func blockHeightDidChange(_ block: BlockView) {
        relayout()
    }

    func blockRequestsFocus(_ block: BlockView) {
        apply(FocusRequest(target: FocusTarget(blockID: block.blockID, selection: nil), reveal: false))
    }

    func blockRequestsSelection(_ block: BlockView) {
        apply(FocusRequest(target: FocusTarget(blockID: block.blockID, selection: nil, editing: false), reveal: false))
    }

    func blockRequestsLeaveEditing(_ block: BlockView) {
        store?.leaveEditing()
    }

    func blockRequestsContinue(_ block: BlockView) {
        syncFocus(from: block)
        store?.continueFromChapterTitle(block.blockID)
    }

    func blockRequestsToggleShownChapter(_ block: BlockView) {
        store?.toggleShownChapter(block.blockID)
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
        let point = convert(event.locationInWindow, from: nil)
        updatePlusButton(at: point)
        updateHover(at: point)
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        refreshHover()
    }

    /// Exactly one block (the one under the pointer) shows its hover controls.
    func updateHover(at point: NSPoint?) {
        let hovered = point.flatMap { p in blockViews.first { !$0.isHidden && $0.frame.contains(p) } }
        for view in blockViews { view.isHovered = view === hovered }
    }

    /// Re-evaluates hover after blocks moved or the view scrolled under a still pointer.
    private func refreshHover() {
        guard let window, window.isKeyWindow else { updateHover(at: nil); return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        updateHover(at: visibleRect.contains(point) ? point : nil)
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(at: nil)
        plusIndex = nil
        plusButton.isHidden = true
    }

    /// The insertion index for a point in a gap between blocks (or just after the last one).
    private func gapIndex(at point: NSPoint) -> Int? {
        let active = Array(activeViews)
        guard editable, !focusMode, !active.isEmpty else { return nil }
        let slack: CGFloat = 5
        for i in 1..<max(active.count, 1) where i < active.count {
            let top = active[i - 1].frame.maxY - slack
            let bottom = active[i].frame.minY + slack
            if point.y >= top && point.y <= bottom { return i }
        }
        let lastBottom = active[active.count - 1].frame.maxY
        if point.y >= lastBottom - slack && point.y <= lastBottom + 36 { return active.count }
        return nil
    }

    private func updatePlusButton(at point: NSPoint) {
        let active = Array(activeViews)
        guard let index = gapIndex(at: point), let first = active.first else {
            plusIndex = nil
            plusButton.isHidden = true
            return
        }
        plusIndex = index
        let y = index < active.count
            ? active[index].frame.minY - Self.blockSpacing / 2
            : active[index - 1].frame.maxY + Self.blockSpacing / 2 + 4
        plusButton.frame = NSRect(x: first.frame.minX + 6, y: y - 10, width: 20, height: 20)
        plusButton.isHidden = false
    }

    @objc private func plusPressed() {
        guard let index = plusIndex else { return }
        plusButton.isHidden = true
        store?.insertBlock(at: firstIndex + index)
    }

    // MARK: - Drag and drop reordering (SPEC §5.4)

    /// Where a drop lands: the list and the index in it, plus the y of the indicator.
    /// A chapter lands only between chapters and never on the shelf (`nil`). While one
    /// chapter is shown its heading stays put and blocks stay below it.
    func dropTarget(at point: NSPoint, dragging id: UUID?) -> (list: BlockList, index: Int, y: CGFloat)? {
        let active = Array(activeViews), parked = Array(parkedViews)
        let gap = Self.blockSpacing / 2
        let isChapter = id.flatMap { viewsByID[$0] }?.isChapter == true
        if isChapter, showsOneChapter { return nil }
        if !shelfHeader.isHidden, point.y > shelfHeader.frame.midY {
            if isChapter { return nil }
            if let i = parked.firstIndex(where: { point.y < $0.frame.midY }) {
                return (.parked, i, parked[i].frame.minY - gap)
            }
            return (.parked, parked.count, parked.last.map { $0.frame.maxY + gap } ?? shelfHeader.frame.maxY + gap)
        }
        var index = active.firstIndex { point.y < $0.frame.midY } ?? active.count
        if isChapter, let store { index = store.document.chapterBoundary(nearest: index) }
        if showsOneChapter { index = max(index, 1) }
        if active.indices.contains(index) { return (.active, firstIndex + index, active[index].frame.minY - gap) }
        return (.active, firstIndex + active.count, active.last.map { $0.frame.maxY + gap } ?? Self.topMargin)
    }

    private func showDropIndicator(at y: CGFloat) {
        guard let first = blockViews.first else { return }
        let area = first.blockArea
        dropIndicator.frame = NSRect(x: first.frame.minX + area.minX, y: y - 1, width: area.width, height: 2)
        dropIndicator.isHidden = false
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard editable, let string = sender.draggingPasteboard.string(forType: .writingBlock) else { return [] }
        autoscroll(with: NSApp.currentEvent ?? NSEvent())
        let point = convert(sender.draggingLocation, from: nil)
        guard let target = dropTarget(at: point, dragging: UUID(uuidString: string)) else {
            draggingExited(sender)
            return []
        }
        dropTargetValue = (target.list, target.index)
        showDropIndicator(at: target.y)
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropIndicator.isHidden = true
        dropTargetValue = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropIndicator.isHidden = true
        guard let string = sender.draggingPasteboard.string(forType: .writingBlock),
              let id = UUID(uuidString: string), let target = dropTargetValue else { return false }
        dropTargetValue = nil
        store?.moveBlock(id, to: target.list, at: target.index)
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
        view.onScrolledUnderToolbar = { [weak store] under in
            // Outside the SwiftUI update that may be running.
            DispatchQueue.main.async { store?.canvasIsUnderToolbar = under }
        }
        return view
    }

    func updateNSView(_ view: CanvasScrollView, context: Context) {
        view.canvas.sync(CanvasState(
            blocks: store.canvasBlocks,
            focusedBlockID: store.focusedBlockID,
            isEditing: store.isEditing,
            focusRequest: store.focusRequest,
            style: style,
            editable: !store.isReadOnly,
            hideAllReferences: store.document.settings.hideAllReferences,
            parked: store.canvasParked,
            showsParked: store.showsParkedShelf,
            focusMode: store.isFocusMode,
            typewriter: Preferences.shared.typewriterScrolling,
            referenceDisplay: Preferences.shared.referenceDisplay,
            focusDimming: Preferences.shared.focusDimming,
            findMatches: store.findMatches,
            findCurrent: store.findCurrent,
            findReveal: store.findReveal,
            review: store.reviewComparison,
            reviewReveal: store.reviewReveal,
            moveReveal: store.moveReveal,
            shownChapterID: store.shownChapterRange == nil ? nil : store.shownChapterID,
            firstIndex: store.shownChapterRange?.lowerBound ?? 0
        ))
    }
}

/// The quiet "Parked" divider above the shelf (SPEC §4). Click to collapse or expand.
final class ShelfHeaderView: NSView {
    static let height: CGFloat = 22
    var onToggle: (() -> Void)?
    private var title = "Parked"
    private var expanded = true

    override var isFlipped: Bool { true }

    func update(count: Int, expanded: Bool) {
        let title = "Parked · \(count)"
        guard title != self.title || expanded != self.expanded else { return }
        self.title = title
        self.expanded = expanded
        toolTip = expanded ? "Collapse the Parked shelf" : "Show the Parked shelf"
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: Theme.inkSecondary,
        ]
        let label = "\(expanded ? "▾" : "▸")  \(title)" as NSString
        let size = label.size(withAttributes: attributes)
        let midY = (bounds.height / 2).rounded() + 0.5
        let labelX = (bounds.width - size.width) / 2
        label.draw(at: NSPoint(x: labelX, y: midY - size.height / 2), withAttributes: attributes)
        Theme.hairline.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.move(to: NSPoint(x: 0, y: midY)); path.line(to: NSPoint(x: labelX - 10, y: midY))
        path.move(to: NSPoint(x: labelX + size.width + 10, y: midY)); path.line(to: NSPoint(x: bounds.width, y: midY))
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) { onToggle?() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Reports whether content has scrolled under the toolbar (offset past the top inset).
@MainActor
protocol ReportsScrollUnderToolbar: NSScrollView {
    var onScrolledUnderToolbar: ((Bool) -> Void)? { get }
    var lastReportedUnderToolbar: Bool? { get set }
}

extension ReportsScrollUnderToolbar {
    func reportScrollUnderToolbar() {
        let offset = contentView.bounds.minY + contentInsets.top
        let under = offset > 0.5
        guard under != lastReportedUnderToolbar else { return }
        lastReportedUnderToolbar = under
        onScrolledUnderToolbar?(under)
    }
}
