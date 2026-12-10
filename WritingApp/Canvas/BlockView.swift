import AppKit
import WritingCore

/// One block on the canvas: its editable text, plus (later) the reference
/// text and the margin controls. Draws the active-block tint and left rule.
final class BlockView: NSView, NSTextViewDelegate, NSTextStorageDelegate {
    let blockID: UUID
    let textView = BlockTextView.make()

    /// Horizontal padding between the tinted area and the text column.
    static let horizontalPadding: CGFloat = 18
    static let verticalPadding: CGFloat = 10

    var onTextChange: ((UUID, String) -> Void)?
    var onHeightChange: (() -> Void)?

    private(set) var style: TextStyle
    private(set) var cachedHeight: CGFloat = 0
    private var measuredWidth: CGFloat = -1
    private var isActive = false { didSet { if isActive != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    init(blockID: UUID, text: String, style: TextStyle, editable: Bool) {
        self.blockID = blockID
        self.style = style
        super.init(frame: .zero)
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.isEditable = editable
        textView.typingAttributes = style.baseAttributes
        textView.string = text
        textView.onFocusChange = { [weak self] focused in self?.isActive = focused }
        addSubview(textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Model → view

    var text: String { textView.string }

    /// Replaces the text (undo, external change). Keeps the cursor if it still fits.
    func setText(_ text: String) {
        guard text != textView.string else { return }
        let selection = textView.selectedRange()
        textView.string = text
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        invalidateHeight()
    }

    func setStyle(_ newStyle: TextStyle) {
        guard newStyle != style else { return }
        style = newStyle
        textView.typingAttributes = style.baseAttributes
        if let storage = textView.textStorage { MarkdownStyler.apply(style, to: storage) }
        invalidateHeight()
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

    private func invalidateHeight() {
        guard measuredWidth > 0 else { return }
        let old = cachedHeight
        measure()
        if cachedHeight != old { onHeightChange?() }
    }

    private func measure() {
        let textHeight = textView.measuredHeight(minimum: style.lineHeight)
        textView.frame = NSRect(x: Self.horizontalPadding, y: Self.verticalPadding,
                                width: measuredWidth, height: textHeight)
        cachedHeight = textHeight + 2 * Self.verticalPadding
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard isActive else { return }
        Theme.activeBlockTint.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        Theme.accent.withAlphaComponent(0.55).setFill()
        NSRect(x: 0, y: 6, width: 2, height: bounds.height - 12).fill()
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
        invalidateHeight()
        onTextChange?(blockID, textView.string)
    }
}
