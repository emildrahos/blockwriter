import AppKit
import WritingCore

/// Applies live light-Markdown styling to a block's text storage: bold/italic fonts on
/// the content. Markers are hidden (rendered-only, the default, SPEC §11) or shown in
/// `inkFaint` when `style.showsMarkers` is on (iA Writer style, SPEC §5.12).
enum MarkdownStyler {
    /// Styles text already on screen (a font or theme change). As one edit: otherwise every
    /// emphasised word invalidates the layout again, which takes seconds in a huge block.
    /// Not for `willProcessEditing`, which is already inside an edit.
    static func restyle(_ style: TextStyle, _ storage: NSTextStorage,
                        color: NSColor = Theme.ink, markerColor: NSColor = Theme.inkFaint) {
        storage.beginEditing()
        apply(style, to: storage, color: color, markerColor: markerColor)
        storage.endEditing()
    }

    static func apply(_ style: TextStyle, to storage: NSTextStorage,
                      color: NSColor = Theme.ink, markerColor: NSColor = Theme.inkFaint) {
        let full = NSRange(location: 0, length: storage.length)
        storage.setAttributes(style.attributes(color: color), range: full)
        guard full.length > 0 else { return }

        let spans = MarkdownScanner.spans(in: storage.string)
        guard !spans.isEmpty else { return }

        var bold = IndexSet()
        var italic = IndexSet()
        var markers = IndexSet()
        for span in spans {
            let content = span.content
            if let r = Range(content) {
                if span.kind == .bold { bold.insert(integersIn: r) } else { italic.insert(integersIn: r) }
            }
            if let r = Range(span.openMarker) { markers.insert(integersIn: r) }
            if let r = Range(span.closeMarker) { markers.insert(integersIn: r) }
        }

        let both = bold.intersection(italic)
        for r in bold.subtracting(both).rangeView { storage.addAttribute(.font, value: style.boldFont, range: NSRange(r)) }
        for r in italic.subtracting(both).rangeView { storage.addAttribute(.font, value: style.italicFont, range: NSRange(r)) }
        for r in both.rangeView { storage.addAttribute(.font, value: style.boldItalicFont, range: NSRange(r)) }
        if style.showsMarkers {
            for r in markers.rangeView { storage.addAttribute(.foregroundColor, value: markerColor, range: NSRange(r)) }
        } else {
            let hidden: [NSAttributedString.Key: Any] = [.font: style.hiddenMarkerFont, .foregroundColor: NSColor.clear]
            for r in markers.rangeView { storage.addAttributes(hidden, range: NSRange(r)) }
        }
    }
}
