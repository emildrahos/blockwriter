import AppKit

/// The editable text of one block: TextKit 2 `NSTextView`, plain text,
/// every automatic substitution and checker off (SPEC §5.12), undo owned
/// by the store (SPEC §11).
final class BlockTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    /// Asked on mouse down; returning true swallows the click (the first click on an
    /// unfocused block only selects it, SPEC §11).
    var interceptsClick: (() -> Bool)?

    override func mouseDown(with event: NSEvent) {
        if interceptsClick?() == true { return }
        super.mouseDown(with: event)
    }

    /// Arrow instead of the I-beam while a click would only select the block.
    var usesArrowCursor = false {
        didSet {
            guard usesArrowCursor != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            if usesArrowCursor, isMouseInside { NSCursor.arrow.set() }
        }
    }

    private var isMouseInside: Bool {
        guard let window else { return false }
        return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func resetCursorRects() {
        if usesArrowCursor { addCursorRect(visibleRect, cursor: .arrow) } else { super.resetCursorRects() }
    }

    override func cursorUpdate(with event: NSEvent) {
        if usesArrowCursor { NSCursor.arrow.set() } else { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if usesArrowCursor { NSCursor.arrow.set() }
    }

    static func make() -> BlockTextView {
        let view = BlockTextView(usingTextLayoutManager: true)
        view.configure()
        return view
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = false
        usesFindBar = false
        isIncrementalSearchingEnabled = false
        usesFontPanel = false
        usesRuler = false
        allowsImageEditing = false

        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
        mathExpressionCompletionType = .no

        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        textContainer?.containerSize = NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = false
        isHorizontallyResizable = false
        autoresizingMask = []

        insertionPointColor = Theme.ink
        selectedTextAttributes = [.backgroundColor: Theme.selection]
    }

    /// Redraws the text already on screen. TextKit 2 draws it in private subviews, which
    /// neither a rendering attribute change nor this view's own `needsDisplay` refreshes.
    func redrawText() {
        func mark(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(mark)
        }
        mark(self)
    }

    /// Height needed to show all text at the current width.
    func measuredHeight(minimum: CGFloat) -> CGFloat {
        guard let layout = textLayoutManager else { return minimum }
        layout.ensureLayout(for: layout.documentRange)
        var maxY = layout.usageBoundsForTextContainer.maxY
        layout.enumerateTextLayoutFragments(
            from: layout.documentRange.endLocation,
            options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]
        ) { fragment in
            let frame = fragment.layoutFragmentFrame
            maxY = max(maxY, frame.maxY)
            if let last = fragment.textLineFragments.last {
                maxY = max(maxY, frame.minY + last.typographicBounds.maxY)
            }
            return false
        }
        return max(ceil(maxY), minimum)
    }

    /// The rect of a UTF-16 range in this view's coordinates (a caret-sized rect for an
    /// empty range), or `nil` if it can't be laid out.
    func rect(for range: NSRange) -> NSRect? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let textRange = content.textRange(for: range) else { return nil }
        layout.ensureLayout(for: textRange)
        var result: NSRect?
        layout.enumerateTextSegments(in: textRange, type: range.length == 0 ? .selection : .standard,
                                     options: range.length == 0 ? [] : [.rangeNotRequired]) { _, frame, _, _ in
            result = result.map { $0.union(frame) } ?? frame
            return true
        }
        guard var rect = result else { return nil }
        if rect.height < 1 { rect.size.height = font?.boundingRectForFont.height ?? 16 }
        let origin = textContainerOrigin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    // MARK: Plain-text paste

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: Focus

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            setInsertionIndicatorsHidden(false)
            onFocusChange?(true)
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        // Collapse first, while still first responder: changing the selection after
        // resigning can leave a second, inactive cursor drawn (SPEC §11).
        let selection = selectedRange()
        if selection.length > 0 { setSelectedRange(NSRange(location: selection.location, length: 0)) }
        let ok = super.resignFirstResponder()
        if ok {
            setInsertionIndicatorsHidden(true)
            onFocusChange?(false)
        }
        return ok
    }

    /// Only the focused block shows a cursor.
    private func setInsertionIndicatorsHidden(_ hidden: Bool) {
        for case let indicator as NSTextInsertionIndicator in subviews {
            indicator.displayMode = hidden ? .hidden : .automatic
        }
    }
}

extension NSTextContentManager {
    /// The text range for a UTF-16 `NSRange`, or `nil` if it is out of bounds.
    func textRange(for range: NSRange) -> NSTextRange? {
        guard let start = location(documentRange.location, offsetBy: range.location),
              let end = location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }
}
