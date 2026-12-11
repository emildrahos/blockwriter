import AppKit
import Observation

/// Body typefaces (SPEC §6).
enum Typeface: String, CaseIterable, Identifiable {
    case serif, sans, mono

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .serif: "Serif (New York)"
        case .sans: "Sans (SF Pro)"
        case .mono: "Mono (SF Mono)"
        }
    }

    /// Body text weight: light, so long text reads calmly (SPEC §11).
    static let bodyWeight: NSFont.Weight = .light
    /// Weight for `**bold**`.
    static let boldWeight: NSFont.Weight = .semibold

    func font(size: CGFloat, weight: NSFont.Weight = Typeface.bodyWeight) -> NSFont {
        switch self {
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            if let serif = base.fontDescriptor.withDesign(.serif) {
                return NSFont(descriptor: serif, size: size) ?? base
            }
            return base
        case .sans:
            return NSFont.systemFont(ofSize: size, weight: weight)
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
    }
}

/// App-wide preferences (SPEC §11): typeface, text size, typewriter scrolling.
@Observable
final class Preferences {
    static let shared = Preferences()

    static let minTextSize: CGFloat = 12
    static let maxTextSize: CGFloat = 24
    static let defaultTextSize: CGFloat = 15

    var typeface: Typeface {
        didSet { UserDefaults.standard.set(typeface.rawValue, forKey: "typeface") }
    }

    var textSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(textSize), forKey: "textSize") }
    }

    var typewriterScrolling: Bool {
        didSet { UserDefaults.standard.set(typewriterScrolling, forKey: "typewriterScrolling") }
    }

    /// Show the `**` / `*` markers (faint) instead of only the rendered emphasis (SPEC §11).
    var showsMarkdownMarkers: Bool {
        didSet { UserDefaults.standard.set(showsMarkdownMarkers, forKey: "showsMarkdownMarkers") }
    }

    private init() {
        let defaults = UserDefaults.standard
        typeface = Typeface(rawValue: defaults.string(forKey: "typeface") ?? "") ?? .sans
        let size = defaults.double(forKey: "textSize")
        textSize = size == 0 ? Self.defaultTextSize : min(max(CGFloat(size), Self.minTextSize), Self.maxTextSize)
        typewriterScrolling = defaults.bool(forKey: "typewriterScrolling")
        showsMarkdownMarkers = defaults.bool(forKey: "showsMarkdownMarkers")
    }

    var textStyle: TextStyle { TextStyle(typeface: typeface, size: textSize, showsMarkers: showsMarkdownMarkers) }

    /// ⌘+ / ⌘− / ⌘0 (SPEC §6): 1 pt steps within 12–24 pt.
    func makeTextBigger() { textSize = min(textSize + 1, Self.maxTextSize) }
    func makeTextSmaller() { textSize = max(textSize - 1, Self.minTextSize) }
    func resetTextSize() { textSize = Self.defaultTextSize }
    var canMakeTextBigger: Bool { textSize < Self.maxTextSize }
    var canMakeTextSmaller: Bool { textSize > Self.minTextSize }
}

/// Everything the editor needs to lay out body text. Value type so the
/// canvas can cheaply detect style changes.
struct TextStyle: Equatable {
    let typeface: Typeface
    let size: CGFloat
    /// `false`: markers are hidden and only the rendered bold/italic shows (the default).
    var showsMarkers = false

    var font: NSFont { typeface.font(size: size) }
    var boldFont: NSFont { typeface.font(size: size, weight: Typeface.boldWeight) }
    var italicFont: NSFont { font.withTraits(.italic) }
    var boldItalicFont: NSFont { boldFont.withTraits(.italic) }

    /// About 1.5× the font size (SPEC §6).
    var lineHeight: CGFloat { (size * 1.5).rounded() }

    /// Vertically centres glyphs within the taller line.
    var baselineOffset: CGFloat {
        let f = font
        let natural = f.ascender - f.descender + f.leading
        return ((lineHeight - natural) / 4).rounded()
    }

    var paragraphStyle: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        p.lineBreakMode = .byWordWrapping
        return p
    }

    /// Column width for about 66 characters of body text.
    var columnWidth: CGFloat {
        let sample = "the quick brown fox jumps over the lazy dog, Příliš žluťoučký kůň"
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return (width / CGFloat(sample.count) * 66).rounded()
    }

    var baseAttributes: [NSAttributedString.Key: Any] { attributes(color: Theme.ink) }

    /// Hidden markers: a vanishingly small, transparent glyph (the characters stay in the text).
    var hiddenMarkerFont: NSFont { typeface.font(size: 0.1) }

    func attributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: paragraphStyle, .baselineOffset: baselineOffset]
    }
}

extension NSFont {
    func withTraits(_ traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let descriptor = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}
