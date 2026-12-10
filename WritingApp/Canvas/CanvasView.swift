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

final class CanvasDocumentView: NSView {
    private(set) var blockViews: [BlockView] = []
    private var style = Preferences.shared.textStyle
    private var editable = true
    private var didInitialFocus = false

    var onTextChange: ((UUID, String) -> Void)?

    static let minSideMargin: CGFloat = 32
    static let blockSpacing: CGFloat = 14
    static let topMargin: CGFloat = 48
    static let bottomMargin: CGFloat = 160

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.paper.setFill()
        dirtyRect.fill()
    }

    // MARK: Sync with the model

    func sync(blocks: [Block], style newStyle: TextStyle, editable newEditable: Bool) {
        var existing = Dictionary(uniqueKeysWithValues: blockViews.map { ($0.blockID, $0) })
        var ordered: [BlockView] = []
        for block in blocks {
            let text = block.currentVersion.text
            if let view = existing.removeValue(forKey: block.id) {
                view.setText(text)
                ordered.append(view)
            } else {
                let view = BlockView(blockID: block.id, text: text, style: newStyle, editable: newEditable)
                view.onTextChange = { [weak self] id, text in self?.onTextChange?(id, text) }
                view.onHeightChange = { [weak self] in self?.relayout() }
                addSubview(view)
                ordered.append(view)
            }
        }
        for view in existing.values { view.removeFromSuperview() }
        blockViews = ordered

        for view in blockViews {
            view.setStyle(newStyle)
            view.setEditable(newEditable)
        }
        style = newStyle
        editable = newEditable
        relayout()
        focusLastBlockIfNeeded()
    }

    // MARK: Layout

    func relayout() {
        guard let scrollView = enclosingScrollView else { return }
        let width = scrollView.contentSize.width
        let column = max(120, min(style.columnWidth, width - 2 * Self.minSideMargin - 2 * BlockView.horizontalPadding))
        let x = ((width - column) / 2 - BlockView.horizontalPadding).rounded()

        var y = Self.topMargin
        for view in blockViews {
            let height = view.layout(columnWidth: column)
            let frame = NSRect(x: x, y: y, width: column + 2 * BlockView.horizontalPadding, height: height)
            if view.frame != frame { view.frame = frame }
            y += height + Self.blockSpacing
        }
        let total = max(y + Self.bottomMargin, scrollView.contentSize.height)
        let size = NSSize(width: width, height: total)
        if frame.size != size { setFrameSize(size) }
    }

    // MARK: Focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusLastBlockIfNeeded()
    }

    private func focusLastBlockIfNeeded() {
        // On open, the cursor goes to the end of the last block, ready to continue writing.
        guard !didInitialFocus, let window, let last = blockViews.last else { return }
        didInitialFocus = true
        DispatchQueue.main.async {
            window.makeFirstResponder(last.textView)
            last.textView.setSelectedRange(NSRange(location: (last.text as NSString).length, length: 0))
        }
    }

    /// Clicks in empty canvas space put the cursor at the end of the nearest block.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let target = blockViews.min { abs($0.frame.midY - point.y) < abs($1.frame.midY - point.y) }
        guard let target else { return }
        window?.makeFirstResponder(target.textView)
        target.textView.setSelectedRange(NSRange(location: (target.text as NSString).length, length: 0))
    }
}

/// SwiftUI bridge for the canvas.
struct CanvasRepresentable: NSViewRepresentable {
    let store: DocumentStore
    let style: TextStyle

    func makeNSView(context: Context) -> CanvasScrollView {
        let view = CanvasScrollView(frame: .zero)
        view.canvas.onTextChange = { [weak store] id, text in
            store?.userEditedText(text, blockID: id)
        }
        return view
    }

    func updateNSView(_ view: CanvasScrollView, context: Context) {
        view.canvas.sync(blocks: store.document.blocks, style: style, editable: !store.isReadOnly)
    }
}
