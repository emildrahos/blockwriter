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

    func font(size: CGFloat) -> NSFont {
        switch self {
        case .serif:
            let base = NSFont.systemFont(ofSize: size)
            if let serif = base.fontDescriptor.withDesign(.serif) {
                return NSFont(descriptor: serif, size: size) ?? base
            }
            return base
        case .sans:
            return NSFont.systemFont(ofSize: size)
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

/// App-wide preferences (SPEC §11): typeface, text size, typewriter scrolling.
@Observable
final class Preferences {
    static let shared = Preferences()

    static let minTextSize: CGFloat = 14
    static let maxTextSize: CGFloat = 24
    static let defaultTextSize: CGFloat = 18

    var typeface: Typeface {
        didSet { UserDefaults.standard.set(typeface.rawValue, forKey: "typeface") }
    }

    var textSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(textSize), forKey: "textSize") }
    }

    var typewriterScrolling: Bool {
        didSet { UserDefaults.standard.set(typewriterScrolling, forKey: "typewriterScrolling") }
    }

    private init() {
        let defaults = UserDefaults.standard
        typeface = Typeface(rawValue: defaults.string(forKey: "typeface") ?? "") ?? .serif
        let size = defaults.double(forKey: "textSize")
        textSize = size == 0 ? Self.defaultTextSize : min(max(CGFloat(size), Self.minTextSize), Self.maxTextSize)
        typewriterScrolling = defaults.bool(forKey: "typewriterScrolling")
    }

    var textStyle: TextStyle { TextStyle(typeface: typeface, size: textSize) }
}

/// Everything the editor needs to lay out body text. Value type so the
/// canvas can cheaply detect style changes.
struct TextStyle: Equatable {
    let typeface: Typeface
    let size: CGFloat

    var font: NSFont { typeface.font(size: size) }
    var boldFont: NSFont { font.withTraits(.bold) }
    var italicFont: NSFont { font.withTraits(.italic) }
    var boldItalicFont: NSFont { font.withTraits([.bold, .italic]) }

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

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: Theme.ink, .paragraphStyle: paragraphStyle, .baselineOffset: baselineOffset]
    }
}

extension NSFont {
    func withTraits(_ traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let descriptor = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}
