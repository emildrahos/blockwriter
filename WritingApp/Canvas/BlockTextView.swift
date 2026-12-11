import AppKit

/// The editable text of one block: TextKit 2 `NSTextView`, plain text,
/// every automatic substitution and checker off (SPEC §5.12), undo owned
/// by the store (SPEC §11).
final class BlockTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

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

    // MARK: Plain-text paste

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: Focus

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            // No grey leftover selection in blocks that lost focus (SPEC §11).
            let selection = selectedRange()
            if selection.length > 0 { setSelectedRange(NSRange(location: selection.location, length: 0)) }
            onFocusChange?(false)
        }
        return ok
    }
}
