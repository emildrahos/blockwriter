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

/// What a block shows besides its text: version position and the reference (SPEC §5.3).
struct BlockPresentation: Equatable {
    var text: String
    var versionNumber: Int
    var versionCount: Int
    var canStepBack: Bool
    var canStepForward: Bool
    /// The visible reference, if any.
    var reference: Reference?
    /// Margin marks (SPEC §5.8).
    var label: BlockLabel?
    var hasNote = false
    /// A chapter heading (SPEC §11). Never changes for a block.
    var isChapter = false
    /// The current version was added by an AI app and isn't checked yet (SPEC §11, AI access).
    var isAI = false
    /// The whole block is new, not just a version.
    var isNewFromAI = false
    /// Decided since the document was opened: kept (`true`) or rejected.
    var isAIKept: Bool?

    struct Reference: Equatable {
        var number: Int
        var text: String
    }

    init(block: Block, hideAllReferences: Bool, decision: AIDecision? = nil) {
        let current = block.currentVersion
        text = current.text
        versionNumber = current.number
        versionCount = block.versions.count
        canStepBack = block.versions.contains { $0.number < current.number }
        canStepForward = block.versions.contains { $0.number > current.number }
        if block.showsReference(hideAll: hideAllReferences), let ref = block.referenceVersion {
            reference = Reference(number: ref.number, text: ref.text)
        }
        label = block.label
        isChapter = block.isChapter
        isAI = current.needsReview
        isNewFromAI = block.isNewFromAI
        if !isAI, let decision, decision.versionID == current.id { isAIKept = decision.isKept }
        hasNote = !block.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(text: String) {
        self.text = text
        versionNumber = 1
        versionCount = 1
        canStepBack = false
        canStepForward = false
    }
}

/// Callbacks from a block to the canvas.
@MainActor
protocol BlockViewDelegate: AnyObject {
    func blockTextDidChange(_ block: BlockView)
    func blockSelectionDidChange(_ block: BlockView)
    func blockDidBeginEditing(_ block: BlockView)
    func blockHeightDidChange(_ block: BlockView)
    func blockRequestsLeaveEditing(_ block: BlockView)
    /// Return in a chapter title: on to the chapter's first block.
    func blockRequestsContinue(_ block: BlockView)
    /// The heading's button: show only this chapter, or everything again.
    func blockRequestsToggleShownChapter(_ block: BlockView)
    /// A click in the block's padding (not on its text): edit it, cursor at the end.
    func blockRequestsFocus(_ block: BlockView)
    /// Select the block without editing it (first click on an unfocused block).
    func blockRequestsSelection(_ block: BlockView)
    /// The version control's arrows.
    func blockRequestsVersionStep(_ block: BlockView, by delta: Int)
    func blockDecidesAIVersion(_ block: BlockView, keep: Bool)
    /// The menu behind the version control's number.
    func blockVersionMenu(_ block: BlockView) -> NSMenu?
}

/// One block on the canvas: margin controls in a left gutter, then the tinted
/// block area with its editable text (later also the reference text).
final class BlockView: NSView, NSTextViewDelegate, NSTextStorageDelegate {
    let blockID: UUID
    let textView = BlockTextView.make()
    weak var delegate: BlockViewDelegate?
    /// Where the canvas layout puts this block; `frame` lags behind while a reorder animates.
    var targetFrame: NSRect = .zero

    /// Width of the left gutter that holds the drag handle.
    static let gutter: CGFloat = 36
    /// Width of the right margin that holds the version control.
    static let trailingGutter: CGFloat = 84
    /// Space between the text and the reference separator, and the separator's height.
    static let referenceGap: CGFloat = 12
    static let referenceSeparatorHeight: CGFloat = 20
    /// Padding between the tinted area and the text column.
    static let horizontalPadding: CGFloat = 18
    static let verticalPadding: CGFloat = 10

    /// The block's own text style: the canvas style, or its heading variant.
    private(set) var style: TextStyle
    var isChapter: Bool { presentation.isChapter }
    private(set) var cachedHeight: CGFloat = 0
    /// The text last shown or reported; lets the canvas skip unchanged blocks cheaply.
    private(set) var lastText: String
    private var measuredWidth: CGFloat = -1

    private let handle = DragHandleView()
    let versionControl = VersionControlView(frame: .zero)
    /// On chapter headings, in the version control's place: show only this chapter.
    private(set) var chapterButton: NSButton?
    var isShownAlone = false {
        didSet { if isShownAlone != oldValue { updateChapterButton(); updateControls() } }
    }
    /// Read-only, selectable text of the reference version (SPEC §5.3). Created on first use:
    /// most blocks never show a reference, and a text view per block doubles opening time.
    private(set) lazy var referenceTextView: BlockTextView = {
        let view = BlockTextView.make()
        view.isEditable = false
        view.isSelectable = true
        view.isHidden = true
        if measuredWidth > 0 {
            view.frame.size.width = measuredWidth
            view.textContainer?.containerSize = NSSize(width: measuredWidth, height: .greatestFiniteMagnitude)
        }
        addSubview(view)
        hasReferenceView = true
        return view
    }()
    private var hasReferenceView = false
    private(set) var presentation: BlockPresentation
    private var referenceHeight: CGFloat = 0
    private var separatorY: CGFloat?
    /// Set by the canvas, which tracks the pointer for all blocks at once: per-block
    /// enter/exit events get lost when blocks move under a still pointer.
    var isHovered = false {
        didSet { if isHovered != oldValue { updateControls(); needsDisplay = true } }
    }

    var focusState: BlockFocusState = .none {
        didSet {
            if focusState != oldValue { needsDisplay = true; updateControls(); updateDimming() }
            textView.usesArrowCursor = focusState == .none
        }
    }

    /// Parked blocks are rendered slightly dimmed (SPEC §4), except while focused.
    var isParked = false {
        didSet { if isParked != oldValue { updateDimming() } }
    }

    /// Focus mode dims every block but the focused one (SPEC §5.16).
    var isDimmedByFocusMode = false {
        didSet { if isDimmedByFocusMode != oldValue { updateDimming(animated: true) } }
    }

    /// Opacity while dimmed by focus mode (Settings ▸ Editor ▸ Focus mode dimming).
    var focusModeAlpha: CGFloat = FocusDimming.medium.alpha {
        didSet { if focusModeAlpha != oldValue { updateDimming(animated: true) } }
    }

    private func updateDimming(animated: Bool = false) {
        let alpha: CGFloat = isDimmedByFocusMode ? focusModeAlpha : (isParked && focusState == .none) ? 0.6 : 1
        guard alphaValue != alpha else { return }
        if animated, window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                animator().alphaValue = alpha
            }
        } else {
            alphaValue = alpha
        }
    }

    // MARK: Find highlights (SPEC §5.17)

    private var appliedHighlights: (ranges: [NSRange], current: NSRange?, text: String) = ([], nil, "")

    /// Marks find matches with a background (rendering attributes: not part of the text).
    func setFindHighlights(_ ranges: [NSRange], current: NSRange?) {
        let text = lastText                      // the model text; reading textView.string copies
        guard ranges != appliedHighlights.ranges || current != appliedHighlights.current
                || (!ranges.isEmpty && text != appliedHighlights.text) else { return }
        let hadAny = !appliedHighlights.ranges.isEmpty
        appliedHighlights = (ranges, current, ranges.isEmpty ? "" : text)
        guard hadAny || !ranges.isEmpty else { return }
        Self.highlight(ranges, current: current, in: textView, length: (text as NSString).length, clearing: hadAny)
    }

    /// Words of the reference that an AI version removed or replaced: crossed out.
    private var removedWords: [NSRange] = []

    func setRemovedWords(_ ranges: [NSRange]) {
        guard ranges != removedWords else { return }
        removedWords = ranges
        styleReference()
    }

    private static func highlight(_ ranges: [NSRange], current: NSRange?, in textView: BlockTextView, length: Int, clearing: Bool) {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        if clearing { layout.removeRenderingAttribute(.backgroundColor, for: layout.documentRange) }
        for range in ranges where NSMaxRange(range) <= length {
            guard let textRange = content.textRange(for: range) else { continue }
            let color = range == current ? Theme.findCurrent : Theme.findMatch
            layout.addRenderingAttribute(.backgroundColor, value: color, for: textRange)
        }
        textView.redrawText()
    }

    override var isFlipped: Bool { true }

    convenience init(blockID: UUID, text: String, style: TextStyle, editable: Bool) {
        self.init(blockID: blockID, presentation: BlockPresentation(text: text), style: style, editable: editable)
    }

    init(blockID: UUID, presentation: BlockPresentation, style: TextStyle, editable: Bool) {
        self.blockID = blockID
        let style = presentation.isChapter ? style.chapterHeading : style
        self.style = style
        self.presentation = presentation
        let text = presentation.text
        self.lastText = text
        super.init(frame: .zero)
        wantsLayer = true

        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.isEditable = editable
        textView.typingAttributes = style.baseAttributes
        textView.string = text
        textView.usesArrowCursor = true
        textView.interceptsClick = { [weak self] in
            guard let self, self.focusState == .none else { return false }
            self.delegate?.blockRequestsSelection(self)
            return true
        }
        textView.onFocusChange = { [weak self] focused in
            guard let self, focused else { return }
            self.delegate?.blockDidBeginEditing(self)
        }
        addSubview(textView)

        handle.blockView = self
        handle.toolTip = presentation.isChapter ? "Drag to move the chapter" : "Drag to reorder"
        addSubview(handle)

        versionControl.onStep = { [weak self] delta in
            guard let self else { return }
            self.delegate?.blockRequestsVersionStep(self, by: delta)
        }
        versionControl.onDecide = { [weak self] keep in
            guard let self else { return }
            self.delegate?.blockDecidesAIVersion(self, keep: keep)
        }
        versionControl.menuProvider = { [weak self] in
            guard let self else { return nil }
            return self.delegate?.blockVersionMenu(self)
        }
        addSubview(versionControl)
        applyChrome(presentation)

        if presentation.isChapter {
            let button = NSButton(title: "", target: self, action: #selector(chapterButtonPressed))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.refusesFirstResponder = true
            addSubview(button)
            chapterButton = button
            updateChapterButton()
        }
        updateControls(animated: false)
    }

    @objc private func chapterButtonPressed() { delegate?.blockRequestsToggleShownChapter(self) }

    private func updateChapterButton() {
        let title = isShownAlone ? "Show the whole document" : "Show only this chapter"
        chapterButton?.image = NSImage(systemSymbolName: isShownAlone ? "eye.fill" : "eye", accessibilityDescription: title)
        chapterButton?.contentTintColor = isShownAlone ? Theme.accent : Theme.inkFaint
        chapterButton?.toolTip = title + " (⌥⌘F)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Model → view

    var text: String { textView.string }
    var textLength: Int { (textView.string as NSString).length }

    /// Replaces the text (undo, merge, external change). Keeps the cursor if it still fits.
    func setText(_ text: String) {
        lastText = text
        if isChapter { needsDisplay = true }                    // placeholder
        guard text != textView.string else { return }
        let selection = textView.selectedRange()
        textView.string = text
        textView.setSelectedRange(NSRange(location: min(selection.location, textLength), length: 0))
        invalidateHeight()
    }

    /// Updates text, version control and reference from the model.
    func setPresentation(_ new: BlockPresentation) {
        guard new != presentation else { return }
        let old = presentation
        presentation = new
        if lastText != new.text { setText(new.text) }
        var oldChrome = old
        oldChrome.text = new.text
        guard oldChrome != new else { return }   // only the text changed (typing)
        if old.label != new.label || old.hasNote != new.hasNote { needsDisplay = true }
        applyChrome(new)
        if old.reference != new.reference { invalidateHeight() }
    }

    private func applyChrome(_ p: BlockPresentation) {
        let markChanged = versionControl.isAI != p.isAI || versionControl.isKept != p.isAIKept
        versionControl.update(number: p.versionNumber, count: p.versionCount, isAI: p.isAI, isNew: p.isNewFromAI, isKept: p.isAIKept,
                              canStepBack: p.canStepBack, canStepForward: p.canStepForward)
        if markChanged { updateControls(animated: false) }
        if let reference = p.reference {
            if referenceTextView.string != reference.text {
                referenceTextView.string = reference.text
                styleReference()
            }
            referenceTextView.isHidden = false
            referenceTextView.setAccessibilityLabel("Reference version \(reference.number)")
        } else if hasReferenceView {
            referenceTextView.isHidden = true
        }
        needsDisplay = true
    }

    private func styleReference() {
        guard hasReferenceView, let storage = referenceTextView.textStorage else { return }
        // Quieter than the text above, but readable: at least 4.5:1 in every theme (SPEC §11).
        MarkdownStyler.restyle(style, storage, color: Theme.inkSecondary,
                               markerColor: Theme.inkFaint.withAlphaComponent(0.55))
        // In the text itself: restyling clears it, and it changes no measurements.
        storage.beginEditing()
        storage.removeAttribute(.strikethroughStyle, range: NSRange(location: 0, length: storage.length))
        for range in removedWords where NSMaxRange(range) <= storage.length {
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Theme.ink], range: range)
        }
        storage.endEditing()
    }

    func setStyle(_ canvasStyle: TextStyle) {
        let newStyle = isChapter ? canvasStyle.chapterHeading : canvasStyle
        guard newStyle != style else { return }
        style = newStyle
        textView.typingAttributes = style.baseAttributes
        if let storage = textView.textStorage { MarkdownStyler.restyle(style, storage) }
        styleReference()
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
            if hasReferenceView {
                referenceTextView.frame.size.width = columnWidth
                referenceTextView.textContainer?.containerSize = NSSize(width: columnWidth, height: .greatestFiniteMagnitude)
            }
            measure()
        }
        return cachedHeight
    }

    /// Total width for a given text column.
    static func width(forColumn column: CGFloat) -> CGFloat {
        gutter + 2 * horizontalPadding + column + trailingGutter
    }

    private func invalidateHeight() {
        guard measuredWidth > 0 else { return }
        let old = cachedHeight
        measure()
        if cachedHeight != old { delegate?.blockHeightDidChange(self) }
    }

    private func measure() {
        let x = Self.gutter + Self.horizontalPadding
        let textHeight = textView.measuredHeight(minimum: style.lineHeight)
        textView.frame = NSRect(x: x, y: Self.verticalPadding, width: measuredWidth, height: textHeight)
        var y = Self.verticalPadding + textHeight

        if presentation.reference != nil {
            separatorY = y + Self.referenceGap
            y += Self.referenceGap + Self.referenceSeparatorHeight
            referenceHeight = referenceTextView.measuredHeight(minimum: style.lineHeight)
            referenceTextView.frame = NSRect(x: x, y: y, width: measuredWidth, height: referenceHeight)
            y += referenceHeight
        } else {
            separatorY = nil
        }
        cachedHeight = y + Self.verticalPadding

        // Controls align with the first line.
        let lineMid = Self.verticalPadding + style.lineHeight / 2
        handle.frame = NSRect(x: 8, y: lineMid - 10, width: 16, height: 20)
        let controlSize = versionControl.fittingSize
        // From the column width, not `bounds`: the frame may not be set yet during layout.
        let areaMaxX = Self.gutter + 2 * Self.horizontalPadding + measuredWidth
        versionControl.frame = NSRect(x: areaMaxX + 6, y: lineMid - controlSize.height / 2,
                                      width: min(controlSize.width, Self.trailingGutter - 6), height: controlSize.height)
        // In the padding right of the title; the margin belongs to the versions.
        chapterButton?.frame = NSRect(x: areaMaxX - 24, y: lineMid - 11, width: 24, height: 22)
    }

    /// The tinted block area (between the two gutters).
    var blockArea: NSRect {
        NSRect(x: Self.gutter, y: 0, width: bounds.width - Self.gutter - Self.trailingGutter, height: bounds.height)
    }

    // MARK: Hover controls



    /// A click in the block's padding selects an unfocused block and edits a focused one;
    /// clicks in the margins fall through to the canvas, which clears the focus.
    override func mouseDown(with event: NSEvent) {
        if blockArea.contains(convert(event.locationInWindow, from: nil)) {
            if focusState == .none {
                delegate?.blockRequestsSelection(self)
            } else {
                delegate?.blockRequestsFocus(self)
            }
        } else {
            super.mouseDown(with: event)
        }
    }


    private func updateControls(animated: Bool = true) {
        let handleAlpha: CGFloat = isHovered ? 1 : 0
        // The version control also stays visible while the block is focused, and marks AI versions, checked or not.
        let isActive = isHovered || focusState != .none
        let versionAlpha: CGFloat = isActive || presentation.isAI || presentation.isAIKept != nil ? 1 : 0
        let chapterAlpha: CGFloat = isShownAlone || isActive ? 1 : 0
        if animated, window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                chapterButton?.animator().alphaValue = chapterAlpha
                handle.animator().alphaValue = handleAlpha
                versionControl.animator().alphaValue = versionAlpha
            }
        } else {
            handle.alphaValue = handleAlpha
            versionControl.alphaValue = versionAlpha
            chapterButton?.alphaValue = chapterAlpha
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let area = blockArea
        switch focusState {
        case .none:
            // A chapter title stands on the page itself, like in print.
            if !isChapter {
                Theme.blockFill.setFill()
                NSBezierPath(roundedRect: area, xRadius: 6, yRadius: 6).fill()
            }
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
        if isChapter, lastText.isEmpty {
            NSAttributedString(string: "Chapter title", attributes: style.attributes(color: Theme.inkFaint))
                .draw(in: textView.frame)
        }
        drawReferenceSeparator()
        drawMarginMarks()
    }

    /// Label dot and note glyph in the left margin, on the first line (SPEC §5.8):
    /// `[note] [dot]` next to the block. Both give way to the drag handle on hover.
    private func drawMarginMarks() {
        guard !isHovered else { return }
        let lineMid = Self.verticalPadding + style.lineHeight / 2
        let dotX = Self.gutter - 10
        if let label = presentation.label {
            Theme.label(label).setFill()
            NSBezierPath(ovalIn: NSRect(x: dotX - 4, y: lineMid - 4, width: 8, height: 8)).fill()
        }
        if presentation.hasNote, let glyph = Self.noteGlyph {
            let size = glyph.size
            let centerX = presentation.label == nil ? dotX : dotX - 14
            let rect = NSRect(x: centerX - size.width / 2, y: lineMid - size.height / 2, width: size.width, height: size.height)
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private static let noteGlyph: NSImage? = {
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        guard let base = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Has a note")?
            .withSymbolConfiguration(config) else { return nil }
        return NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            Theme.inkFaint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }()

    /// Dashed hairline with a tiny "v2 · reference" label (SPEC §5.3).
    private func drawReferenceSeparator() {
        guard let y0 = separatorY, let reference = presentation.reference else { return }
        let midY = (y0 + Self.referenceSeparatorHeight / 2).rounded() + 0.5
        let left = textView.frame.minX
        let right = textView.frame.minX + measuredWidth
        let label = "v\(reference.number) · reference" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .regular),
            .foregroundColor: Theme.inkFaint,
        ]
        let size = label.size(withAttributes: attributes)
        let labelX = left + 28
        label.draw(at: NSPoint(x: labelX, y: midY - size.height / 2), withAttributes: attributes)

        Theme.hairline.blended(withFraction: 0.25, of: Theme.inkFaint)?.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.setLineDash([3, 3], count: 2, phase: 0)
        path.move(to: NSPoint(x: left, y: midY))
        path.line(to: NSPoint(x: labelX - 6, y: midY))
        path.move(to: NSPoint(x: labelX + size.width + 6, y: midY))
        path.line(to: NSPoint(x: right, y: midY))
        path.stroke()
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
        pendingCaret = nil
        lastText = textView.string
        if isChapter { needsDisplay = true }                    // placeholder
        invalidateHeight()
        delegate?.blockTextDidChange(self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        // Never type in the hidden markers' invisible font (it would also shrink the caret).
        if !style.showsMarkers, let font = textView.typingAttributes[.font] as? NSFont, font.pointSize < 1 {
            textView.typingAttributes = style.baseAttributes
        }
        delegate?.blockSelectionDidChange(self)
    }

    // MARK: Hidden markers (SPEC §11): the cursor skips them, edits keep them paired.

    private var isRewritingEdit = false
    /// Where the caret belongs after the edit in progress. The styler restyles the whole
    /// block while an edit is processed, which makes NSTextView put the caret at the end
    /// of the block after replacing a selection; this keeps it after the inserted text.
    private var pendingCaret: Int?

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                  toCharacterRange new: NSRange) -> NSRange {
        // During an edit the caret goes where the edit says (see `pendingCaret`).
        if let caret = pendingCaret, new.length == 0, textView === self.textView {
            pendingCaret = nil
            return NSRange(location: min(caret, (textView.string as NSString).length), length: 0)
        }
        guard !style.showsMarkers, textView === self.textView, !isRewritingEdit else { return new }
        let markers = HiddenMarkers(text: textView.string)
        guard !markers.isEmpty else { return new }
        if new.length > 0 { return markers.snapSelection(new) }
        let arrows: Set<NSEvent.SpecialKey> = [.leftArrow, .rightArrow, .upArrow, .downArrow]
        let event = NSApp.currentEvent
        let keyboard = event?.type == .keyDown && event?.specialKey.map(arrows.contains) == true
        let from = keyboard && old.length > 0 ? (new.location > old.location ? NSMaxRange(old) : old.location) : old.location
        return NSRange(location: markers.snapCaret(from: from, to: new.location, keyboard: keyboard), length: 0)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        guard !isRewritingEdit, let replacement = replacementString else { return true }
        if isChapter, replacement.contains(where: \.isNewline) {
            // A title is one line: pasted line breaks become spaces.
            let line = replacement.split(whereSeparator: \.isNewline).joined(separator: " ")
            textView.insertText(line, replacementRange: range)
            return false
        }
        pendingCaret = range.location + (replacement as NSString).length
        guard !style.showsMarkers,
              let edit = HiddenMarkers(text: textView.string).balancedEdit(replacing: range, with: replacement),
              let storage = textView.textStorage else { return true }
        pendingCaret = edit.caret
        isRewritingEdit = true
        defer { isRewritingEdit = false }
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: style.baseAttributes))
        textView.setSelectedRange(NSRange(location: edit.caret, length: 0))
        textView.didChangeText()
        return false
    }

    /// Backspace / Delete next to hidden markers delete the visible character beyond them.
    private func skipHiddenMarkersBeforeDeleting(forward: Bool) {
        guard !style.showsMarkers else { return }
        let selection = textView.selectedRange()
        guard selection.length == 0 else { return }
        let markers = HiddenMarkers(text: textView.string)
        guard !markers.isEmpty else { return }
        let p = markers.skipHidden(from: selection.location, forward: forward)
        if p != selection.location { textView.setSelectedRange(NSRange(location: p, length: 0)) }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)) where isChapter:
            delegate?.blockRequestsContinue(self)
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            skipHiddenMarkersBeforeDeleting(forward: false)
            return false
        case #selector(NSResponder.deleteForward(_:)):
            skipHiddenMarkersBeforeDeleting(forward: true)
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

// MARK: - Version control

/// `‹ v2 / 3 ›` in the block's right margin (SPEC §4). The arrows step through versions; the
/// number opens the version menu. A version added by an AI app shows `AI v2 ✓ ✕` (`AI new ✓ ✕` for a new block) until it is kept
/// or rejected, then `‹ v2 ✓ ›` or `v1 ✕` until the document is closed. Never takes focus. Drawn
/// as one view (no subviews) so 300 blocks stay cheap to create.
final class VersionControlView: NSView, NSViewToolTipOwner {
    var onStep: ((Int) -> Void)?
    var onDecide: ((Bool) -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private(set) var title = "v1"
    private(set) var isAI = false
    private(set) var isKept: Bool?
    private var isNew = false
    private var showsArrows = false
    private var canStepBack = false
    private var canStepForward = false
    private var titleWidth: CGFloat = 0
    private var lastDecision: TimeInterval = 0

    private static let arrowWidth: CGFloat = 12
    private static let decisionWidth: CGFloat = 17
    private static let height: CGFloat = 18
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
    }
    private static let left = symbol("chevron.left", 9, .medium, "Previous version")
    private static let right = symbol("chevron.right", 9, .medium, "Next version")
    private static let keep = symbol("checkmark", 11, .semibold, "Keep")
    private static let reject = symbol("xmark", 11, .semibold, "Reject")

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(number n: Int, count: Int, isAI: Bool, isNew: Bool, isKept: Bool?, canStepBack: Bool, canStepForward: Bool) {
        self.isAI = isAI
        self.isKept = isKept
        if isAI {
            title = isNew ? "AI new" : "AI v\(n)"
        } else if let isKept {
            title = "v\(n) " + (isKept ? "✓" : "✕")
        } else {
            title = count > 1 ? "v\(n) / \(count)" : "v\(n)"
        }
        showsArrows = count > 1 && !isAI
        self.canStepBack = canStepBack
        self.canStepForward = canStepForward
        titleWidth = ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 6
        let width = titleWidth + (showsArrows ? 2 * Self.arrowWidth : 0) + (isAI ? 2 * Self.decisionWidth : 0)
        setFrameSize(NSSize(width: width, height: Self.height))
        self.isNew = isNew
        toolTip = nil
        removeAllToolTips()
        if isAI {
            // The owner isn't retained, so it is the view itself, which is asked for the text.
            for rect in [titleRect, keepRect, rejectRect] { addToolTip(rect, owner: self, userData: nil) }
        } else {
            toolTip = isKept.map { $0 ? "Versions · AI version kept" : "Versions · AI version rejected" } ?? "Versions"
        }
        let state = isAI ? ", added by an AI app, not checked" : isKept.map { $0 ? ", AI version kept" : ", AI version rejected" } ?? ""
        setAccessibilityLabel("Version \(n) of \(count)" + state)
        setAccessibilityCustomActions(isAI ? [
            NSAccessibilityCustomAction(name: "Keep") { [weak self] in self?.onDecide?(true); return true },
            NSAccessibilityCustomAction(name: "Reject") { [weak self] in self?.onDecide?(false); return true },
        ] : [])
        needsDisplay = true
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        aiToolTip(at: point)
    }

    func aiToolTip(at point: NSPoint) -> String {
        if point.x >= rejectRect.minX { return isNew ? "Reject: move to the Trash (⌥⌘⌫)" : "Reject: go back to your text (⌥⌘⌫)" }
        if point.x >= keepRect.minX { return "Keep (⌥⌘K)" }
        return isNew ? "New block from an AI app, not checked yet" : "Added by an AI app, not checked yet"
    }

    override var fittingSize: NSSize { frame.size }

    private var titleRect: NSRect {
        NSRect(x: showsArrows ? Self.arrowWidth : 0, y: 0, width: titleWidth, height: Self.height)
    }
    private var keepRect: NSRect { NSRect(x: titleRect.maxX, y: 0, width: Self.decisionWidth, height: Self.height) }
    private var rejectRect: NSRect { keepRect.offsetBy(dx: Self.decisionWidth, dy: 0) }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: Theme.inkFaint]
        let size = (title as NSString).size(withAttributes: attributes)
        let r = titleRect
        (title as NSString).draw(at: NSPoint(x: r.minX + 3, y: (r.height - size.height) / 2), withAttributes: attributes)
        if isAI {
            drawSymbol(Self.keep, in: keepRect, color: Theme.accent)
            drawSymbol(Self.reject, in: rejectRect, color: Theme.inkSecondary)
        }
        guard showsArrows else { return }
        drawSymbol(Self.left, in: NSRect(x: 0, y: 0, width: Self.arrowWidth, height: Self.height),
                   color: Theme.inkFaint, fraction: canStepBack ? 1 : 0.35)
        drawSymbol(Self.right, in: NSRect(x: r.maxX, y: 0, width: Self.arrowWidth, height: Self.height),
                   color: Theme.inkFaint, fraction: canStepForward ? 1 : 0.35)
    }

    private func drawSymbol(_ image: NSImage?, in rect: NSRect, color: NSColor, fraction: CGFloat = 1) {
        guard let image else { return }
        let tinted = NSImage(size: image.size, flipped: false) { bounds in
            image.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        let origin = NSPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2)
        tinted.draw(in: NSRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver,
                    fraction: fraction, respectFlipped: true, hints: nil)
    }

    override func mouseDown(with event: NSEvent) {
        // A double click on ✓ or ✕ must not also hit what takes their place.
        guard event.timestamp - lastDecision > NSEvent.doubleClickInterval else { return }
        press(at: convert(event.locationInWindow, from: nil), time: event.timestamp)
    }

    func press(at p: NSPoint, time: TimeInterval) {
        if isAI, p.x >= keepRect.minX {
            lastDecision = time
            onDecide?(p.x < rejectRect.minX)
        } else if showsArrows, p.x < Self.arrowWidth {
            if canStepBack { onStep?(-1) }
        } else if showsArrows, p.x >= titleRect.maxX {
            if canStepForward { onStep?(1) }
        } else if let menu = menuProvider?() {
            menu.popUp(positioning: nil, at: NSPoint(x: titleRect.minX, y: bounds.maxY + 4), in: self)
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
    static let writingBlock = NSPasteboard.PasteboardType("com.emildrahos.blockwriter.block")
}
