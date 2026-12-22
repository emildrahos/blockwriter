import AppKit

/// The title of the chapter on screen, floating in the left margin once its heading has
/// scrolled away (SPEC §11). A subview of the scroll view, not of the scrolled canvas, so it
/// stands perfectly still while the text moves. The canvas decides what it shows and where.
final class FloatingChapterTitle: NSView {
    var onClick: (() -> Void)?
    private(set) var title = ""
    private(set) var isShown = false
    /// Lowered by focus mode like everything around the focused block.
    var dimming: CGFloat = 1 {
        didSet { if dimming != oldValue, isShown { alphaValue = dimming } }
    }
    private var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    static let maxLines = 5
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        alphaValue = 0
        toolTip = "Go to the start of the chapter"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func text(_ title: String, color: NSColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right                             // hugs the text column
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }

    /// The size of `title` within `width`, at most `maxLines` lines.
    static func size(of title: String, width: CGFloat) -> NSSize {
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let line = text("X", color: .black).boundingRect(with: NSSize(width: width, height: 1000), options: options).height
        let rect = text(title, color: .black).boundingRect(with: NSSize(width: width, height: 10_000), options: options)
        return NSSize(width: min(ceil(rect.width), width), height: ceil(min(rect.height, line * CGFloat(maxLines))))
    }

    func show(_ newTitle: String, frame newFrame: NSRect) {
        if newTitle != title {
            title = newTitle
            setAccessibilityLabel("Chapter: \(newTitle)")
            needsDisplay = true
        }
        if frame != newFrame {
            if frame.size != newFrame.size { needsDisplay = true }
            frame = newFrame
        }
        setShown(true)
    }

    func hide() { setShown(false) }

    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if !shown { isHovered = false }
        window?.invalidateCursorRects(for: self)
        let alpha = shown ? dimming : 0
        if window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                animator().alphaValue = alpha
            }
        } else {
            alphaValue = alpha
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.text(title, color: isHovered ? Theme.inkSecondary : Theme.inkFaint)
            .draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isShown ? super.hitTest(point) : nil }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func mouseEntered(with event: NSEvent) { isHovered = isShown }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { if isShown { addCursorRect(bounds, cursor: .pointingHand) } }
}
