import AppKit
import SwiftUI
import WritingCore

/// Read mode (SPEC §5.13): the final copy as one seamless, non-editable text in
/// the same typography and centred column as the canvas, Markdown rendered with
/// the markers hidden. Select All and Copy work; Esc (or ⇧⌘E) leaves.
final class ReadModeScrollView: NSScrollView, NSTextViewDelegate, ReportsScrollUnderToolbar {
    let textView = ReadModeTextView(usingTextLayoutManager: true)
    var onExit: (() -> Void)?
    var onScrolledUnderToolbar: ((Bool) -> Void)?
    var lastReportedUnderToolbar: Bool?

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        reportScrollUnderToolbar()
    }
    private var style = Preferences.shared.textStyle
    private(set) var shownBlocks: [String] = []

    static let topMargin: CGFloat = 48
    static let bottomMargin: CGFloat = 160

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = Theme.paper

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.usesFindBar = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
        textView.delegate = self
        textView.onCancel = { [weak self] in self?.onExit?() }
        documentView = textView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var text: String { textView.string }

    func show(blocks: [String], style newStyle: TextStyle) {
        guard blocks != shownBlocks || newStyle != style else { return }
        shownBlocks = blocks
        style = newStyle
        textView.textStorage?.setAttributedString(Self.render(blocks, style: style))
        tile()
    }

    /// Centres the text column like the canvas.
    override func tile() {
        super.tile()
        let width = contentSize.width
        let column = max(120, min(style.columnWidth, width - 2 * CanvasDocumentView.minSideMargin))
        let inset = max(0, ((width - column) / 2).rounded())
        textView.textContainerInset = NSSize(width: inset, height: Self.topMargin)
        textView.textContainer?.containerSize = NSSize(width: column, height: .greatestFiniteMagnitude)
        textView.minSize = NSSize(width: width, height: contentSize.height)
        textView.frame.size.width = width
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self.textView)
        }
    }

    /// Bold/italic rendered, markers removed, blocks separated by one blank line.
    static func render(_ blocks: [String], style: TextStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (i, text) in blocks.enumerated() {
            if i > 0 { result.append(NSAttributedString(string: "\n\n", attributes: style.baseAttributes)) }
            let storage = NSTextStorage(string: text)
            MarkdownStyler.apply(style, to: storage)
            var markers = IndexSet()
            for span in MarkdownScanner.spans(in: text) {
                if let r = Range(span.openMarker) { markers.insert(integersIn: r) }
                if let r = Range(span.closeMarker) { markers.insert(integersIn: r) }
            }
            for r in markers.rangeView.reversed() { storage.deleteCharacters(in: NSRange(r)) }
            result.append(storage)
        }
        return result
    }

    // Esc arrives as cancelOperation.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.complete(_:)) {
            onExit?()
            return true
        }
        return false
    }
}

final class ReadModeTextView: NSTextView {
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }
}

struct ReadModeRepresentable: NSViewRepresentable {
    let store: DocumentStore
    let style: TextStyle

    func makeNSView(context: Context) -> ReadModeScrollView {
        let view = ReadModeScrollView(frame: .zero)
        view.onExit = { [weak store] in store?.exitReadMode() }
        view.onScrolledUnderToolbar = { [weak store] under in
            DispatchQueue.main.async { store?.readModeIsUnderToolbar = under }
        }
        return view
    }

    func updateNSView(_ view: ReadModeScrollView, context: Context) {
        view.show(blocks: store.document.finalCopyBlocks, style: style)
    }
}
