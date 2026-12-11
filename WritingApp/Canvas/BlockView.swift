import AppKit
import WritingCore

/// How a block is highlighted.
enum BlockFocusState {
    case none
    /// Block selected for block-level shortcuts (after Esc).
    case selected
    /// Cursor in the block's text.
    case editing
}

/// Callbacks from a block to the canvas.
@MainActor
protocol BlockViewDelegate: AnyObject {
    func blockTextDidChange(_ block: BlockView)
    func blockSelectionDidChange(_ block: BlockView)
    func blockDidBeginEditing(_ block: BlockView)
    func blockHeightDidChange(_ block: BlockView)
    /// Return on an empty trailing line, or the split button.
    func blockRequestsSplit(_ block: BlockView, at offset: Int?)
    func blockRequestsLeaveEditing(_ block: BlockView)
}

/// One block on the canvas: margin controls in a left gutter, then the tinted
/// block area with its editable text (later also the reference text).
final class BlockView: NSView, NSTextViewDelegate, NSTextStorageDelegate {
    let blockID: UUID
    let textView = BlockTextView.make()
    weak var delegate: BlockViewDelegate?

    /// Width of the left gutter that holds the hover controls.
    static let gutter: CGFloat = 36
    /// Padding between the tinted area and the text column.
    static let horizontalPadding: CGFloat = 18
    static let verticalPadding: CGFloat = 10

    private(set) var style: TextStyle
    private(set) var cachedHeight: CGFloat = 0
    /// The text last shown or reported; lets the canvas skip unchanged blocks cheaply.
    private(set) var lastText: String
    private var measuredWidth: CGFloat = -1

    private let handle = DragHandleView()
    private let splitButton = NSButton()
    private var hoverArea: NSTrackingArea?
    private var isHovered = false { didSet { if isHovered != oldValue { updateControls() } } }

    var focusState: BlockFocusState = .none {
        didSet { if focusState != oldValue { needsDisplay = true; updateControls() } }
    }

    override var isFlipped: Bool { true }

    init(blockID: UUID, text: String, style: TextStyle, editable: Bool) {
        self.blockID = blockID
        self.style = style
        self.lastText = text
        super.init(frame: .zero)
        wantsLayer = true

        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.isEditable = editable
        textView.typingAttributes = style.baseAttributes
        textView.string = text
        textView.onFocusChange = { [weak self] focused in
            guard let self, focused else { return }
            self.delegate?.blockDidBeginEditing(self)
        }
        addSubview(textView)

        handle.blockView = self
        handle.toolTip = "Drag to reorder"
        addSubview(handle)

        splitButton.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Split block at cursor")
        splitButton.isBordered = false
        splitButton.contentTintColor = Theme.inkFaint
        splitButton.toolTip = "Split at cursor (⌘↩)"
        splitButton.target = self
        splitButton.action = #selector(splitPressed)
        splitButton.refusesFirstResponder = true
        addSubview(splitButton)

        updateControls(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Model → view

    var text: String { textView.string }
    var textLength: Int { (textView.string as NSString).length }

    /// Replaces the text (undo, merge, external change). Keeps the cursor if it still fits.
    func setText(_ text: String) {
        lastText = text
        guard text != textView.string else { return }
        let selection = textView.selectedRange()
        textView.string = text
        textView.setSelectedRange(NSRange(location: min(selection.location, textLength), length: 0))
        invalidateHeight()
    }

    func setStyle(_ newStyle: TextStyle) {
        guard newStyle != style else { return }
        style = newStyle
        textView.typingAttributes = style.baseAttributes
        if let storage = textView.textStorage { MarkdownStyler.apply(style, to: storage) }
        if measuredWidth > 0 { measure() }
    }

    func setEditable(_ editable: Bool) {
        if textView.isEditable != editable { textView.isEditable = editable }
    }

    // MARK: Layout

    /// Lays out for a text column of `columnWidth`; returns the block height.
    @discardableResult
    func layout(columnWidth: CGFloat) -> CGFloat {
        if columnWidth != measuredWidth {
            measuredWidth = columnWidth
            textView.frame.size.width = columnWidth
            textView.textContainer?.containerSize = NSSize(width: columnWidth, height: .greatestFiniteMagnitude)
            measure()
        }
        return cachedHeight
    }

    /// Total width for a given text column.
    static func width(forColumn column: CGFloat) -> CGFloat {
        gutter + 2 * horizontalPadding + column
    }

    private func invalidateHeight() {
        guard measuredWidth > 0 else { return }
        let old = cachedHeight
        measure()
        if cachedHeight != old { delegate?.blockHeightDidChange(self) }
    }

    private func measure() {
        let textHeight = textView.measuredHeight(minimum: style.lineHeight)
        textView.frame = NSRect(x: Self.gutter + Self.horizontalPadding, y: Self.verticalPadding,
                                width: measuredWidth, height: textHeight)
        cachedHeight = textHeight + 2 * Self.verticalPadding
        // Controls align with the first line.
        let lineMid = Self.verticalPadding + style.lineHeight / 2
        handle.frame = NSRect(x: 8, y: lineMid - 10, width: 16, height: 20)
        splitButton.frame = NSRect(x: 6, y: lineMid + 12, width: 20, height: 20)
    }

    /// The tinted block area (everything right of the gutter).
    var blockArea: NSRect {
        NSRect(x: Self.gutter, y: 0, width: bounds.width - Self.gutter, height: bounds.height)
    }

    // MARK: Hover controls

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    private func updateControls(animated: Bool = true) {
        let handleAlpha: CGFloat = isHovered ? 1 : 0
        let splitAlpha: CGFloat = (isHovered && textView.isEditable) ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                handle.animator().alphaValue = handleAlpha
                splitButton.animator().alphaValue = splitAlpha
            }
        } else {
            handle.alphaValue = handleAlpha
            splitButton.alphaValue = splitAlpha
        }
    }

    @objc private func splitPressed() {
        delegate?.blockRequestsSplit(self, at: nil)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let area = blockArea
        switch focusState {
        case .none:
            Theme.blockFill.setFill()
            NSBezierPath(roundedRect: area, xRadius: 6, yRadius: 6).fill()
        case .editing, .selected:
            Theme.activeBlockFill.setFill()
            NSBezierPath(roundedRect: area, xRadius: 6, yRadius: 6).fill()
            // Selected without a cursor (after Esc) gets an accent outline instead of the light one.
            let stroke = focusState == .editing ? Theme.activeBlockStroke : Theme.accent.withAlphaComponent(0.45)
            stroke.setStroke()
            let path = NSBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            path.lineWidth = 1
            path.stroke()
        }
    }

    /// Image used while dragging the block.
    func dragImage() -> NSImage {
        let rect = blockArea
        let image = NSImage(size: rect.size)
        if let rep = bitmapImageRepForCachingDisplay(in: rect) {
            cacheDisplay(in: rect, to: rep)
            image.addRepresentation(rep)
        }
        return image
    }

    // MARK: NSTextStorageDelegate — live Markdown styling

    nonisolated func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        // Text storage edits happen on the main thread (the text view is main-actor bound).
        nonisolated(unsafe) let storage = textStorage
        MainActor.assumeIsolated {
            MarkdownStyler.apply(style, to: storage)
        }
    }

    // MARK: NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        lastText = textView.string
        invalidateHeight()
        delegate?.blockTextDidChange(self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        delegate?.blockSelectionDidChange(self)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            // Return on an empty trailing line creates a new block (SPEC §5.1, §11).
            let selection = textView.selectedRange()
            let string = textView.string
            if selection.length == 0, selection.location == textLength, string.hasSuffix("\n") {
                delegate?.blockRequestsSplit(self, at: selection.location)
                return true
            }
            return false
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)):
            // Esc leaves block editing (SPEC §5.19, §11) instead of word completion.
            delegate?.blockRequestsLeaveEditing(self)
            return true
        default:
            return false
        }
    }
}

// MARK: - Drag handle

/// Six dots in the gutter; dragging it starts a block drag.
final class DragHandleView: NSView, NSDraggingSource {
    weak var blockView: BlockView?
    private var mouseDownPoint: NSPoint?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.inkFaint.setFill()
        for row in 0..<3 {
            for column in 0..<2 {
                let dot = NSRect(x: 4 + CGFloat(column) * 6, y: 4 + CGFloat(row) * 5, width: 2.5, height: 2.5)
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let blockView else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
        mouseDownPoint = nil

        let item = NSPasteboardItem()
        item.setString(blockView.blockID.uuidString, forType: .writingBlock)
        let dragging = NSDraggingItem(pasteboardWriter: item)
        let image = blockView.dragImage()
        // Place the image exactly over the block area (handle coordinates, flipped).
        let origin = NSPoint(x: blockView.blockArea.minX - frame.minX, y: -frame.minY)
        dragging.setDraggingFrame(NSRect(origin: origin, size: image.size), contents: image)
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}

extension NSPasteboard.PasteboardType {
    static let writingBlock = NSPasteboard.PasteboardType("com.placeholder.writingapp.block")
}
