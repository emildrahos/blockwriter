import AppKit
import Observation

/// Body typefaces (SPEC §6).
enum Typeface: String, CaseIterable, Identifiable {
    case serif, sans, mono

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .serif: "New York"
        case .sans: "SF Pro"
        case .mono: "SF Mono"
        }
    }

    func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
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

/// Body text weight (Settings ▸ Text).
enum BodyWeight: String, CaseIterable, Identifiable {
    case light, regular
    var id: String { rawValue }
    var displayName: String { self == .light ? "Light" : "Regular" }
    var body: NSFont.Weight { self == .light ? .light : .regular }
    /// `**bold**`: one clear step above the body weight.
    var bold: NSFont.Weight { self == .light ? .semibold : .bold }
}

/// Line height as a multiple of the text size (Settings ▸ Text).
enum LineSpacing: String, CaseIterable, Identifiable {
    case compact, normal, airy
    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }
    var multiplier: CGFloat {
        switch self {
        case .compact: 1.3
        case .normal: 1.5
        case .airy: 1.75
        }
    }
}

/// Width of the block column (Settings ▸ Text).
enum BlockWidth: String, CaseIterable, Identifiable {
    case narrow, medium, wide, extraWide, full
    var id: String { rawValue }
    var displayName: String { self == .extraWide ? "Extra Wide" : rawValue.capitalized }
    /// Characters per line; `nil` = as wide as the window allows.
    var characters: Int? {
        switch self {
        case .narrow: 55
        case .medium: 66
        case .wide: 80
        case .extraWide: 100
        case .full: nil
        }
    }
}

/// When the previous version shows under a block (Settings ▸ Editor).
enum ReferenceDisplay: String, CaseIterable, Identifiable {
    case whileEditing, whenSelected, always, never
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .whileEditing: "While editing"
        case .whenSelected: "When selected"
        case .always: "Always"
        case .never: "Never"
        }
    }

    /// Whether a block in this focus state shows its reference.
    func shows(focused: Bool, editing: Bool) -> Bool {
        switch self {
        case .whileEditing: focused && editing
        case .whenSelected: focused
        case .always: true
        case .never: false
        }
    }
}

/// How strongly focus mode dims the other blocks (Settings ▸ Editor).
enum FocusDimming: String, CaseIterable, Identifiable {
    case subtle, medium, strong
    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }
    /// Opacity of the dimmed blocks.
    var alpha: CGFloat {
        switch self {
        case .subtle: 0.55
        case .medium: 0.3
        case .strong: 0.12
        }
    }
}

/// App-wide preferences (SPEC §11): text appearance and editor switches, edited in
/// Settings (⌘,) and partly in the View menu. Stored in `UserDefaults`.
@Observable
final class Preferences {
    static let shared = Preferences()

    /// The user's defaults; under tests a separate, emptied suite, so test runs (which
    /// host the real app and change preferences) never touch the user's settings.
    static let defaults: UserDefaults = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        else { return .standard }
        let suite = "com.emildrahos.blockwriter.tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }()

    static let minTextSize: CGFloat = 12
    static let maxTextSize: CGFloat = 24
    static let defaultTextSize: CGFloat = 16
    /// The default font (SPEC §11): Charter, a book face that ships with macOS.
    static let defaultFontFamily = "Charter"
    static var defaultFontFamilyIfInstalled: String? {
        NSFontManager.shared.availableFontFamilies.contains(defaultFontFamily) ? defaultFontFamily : nil
    }

    /// One of the built-in typefaces; ignored while `customFontFamily` is set.
    var typeface: Typeface {
        didSet { Self.defaults.set(typeface.rawValue, forKey: "typeface") }
    }

    /// Any installed font family chosen under Settings ▸ Text ▸ Font ▸ Other.
    var customFontFamily: String? {
        didSet { Self.defaults.set(customFontFamily, forKey: "customFontFamily") }
    }

    var textSize: CGFloat {
        didSet { Self.defaults.set(Double(textSize), forKey: "textSize") }
    }

    var bodyWeight: BodyWeight {
        didSet { Self.defaults.set(bodyWeight.rawValue, forKey: "bodyWeight") }
    }

    var lineSpacing: LineSpacing {
        didSet { Self.defaults.set(lineSpacing.rawValue, forKey: "lineSpacing") }
    }

    var blockWidth: BlockWidth {
        didSet { Self.defaults.set(blockWidth.rawValue, forKey: "blockWidth") }
    }

    var typewriterScrolling: Bool {
        didSet { Self.defaults.set(typewriterScrolling, forKey: "typewriterScrolling") }
    }

    var referenceDisplay: ReferenceDisplay {
        didSet { Self.defaults.set(referenceDisplay.rawValue, forKey: "referenceDisplay") }
    }

    var focusDimming: FocusDimming {
        didSet { Self.defaults.set(focusDimming.rawValue, forKey: "focusDimming") }
    }

    /// Settings ▸ Appearance.
    var themeFamily: ThemeFamily {
        didSet {
            Self.defaults.set(themeFamily.rawValue, forKey: "themeFamily")
            Theme.family = themeFamily
        }
    }

    var appearanceMode: AppearanceMode {
        didSet {
            Self.defaults.set(appearanceMode.rawValue, forKey: "appearanceMode")
            applyAppearance()
        }
    }

    /// Use the system accent colour instead of the theme's.
    var usesSystemAccent: Bool {
        didSet {
            Self.defaults.set(usesSystemAccent, forKey: "usesSystemAccent")
            Theme.usesSystemAccent = usesSystemAccent
        }
    }

    /// Sets the app's appearance from `appearanceMode` (call at launch and on change).
    func applyAppearance() {
        NSApp?.appearance = appearanceMode.appearance
    }

    /// Show the `**` / `*` markers (faint) instead of only the rendered emphasis (SPEC §11).
    var showsMarkdownMarkers: Bool {
        didSet { Self.defaults.set(showsMarkdownMarkers, forKey: "showsMarkdownMarkers") }
    }

    /// The floating panel of available shortcuts in the bottom right corner (SPEC §11).
    var showsShortcutHints: Bool {
        didSet { Self.defaults.set(showsShortcutHints, forKey: "showsShortcutHints") }
    }

    /// Settings ▸ AI Access: connected AI apps may read the open documents. Off unless the user
    /// turns it on. (Stored under its first name, so the choice survives the rename.)
    var allowsAIAccess: Bool {
        didSet {
            Self.defaults.set(allowsAIAccess, forKey: "allowsClaudeAccess")
            AIAccess.shared.update(allowed: allowsAIAccess)
        }
    }

    /// Settings ▸ AI Access: connected AI apps may also add versions to blocks. Only counts together
    /// with `allowsAIAccess`.
    var allowsAIVersions: Bool {
        didSet { Self.defaults.set(allowsAIVersions, forKey: "allowsAIVersions") }
    }

    /// Content size of the last used document window; new windows open with it (SPEC §11).
    var windowSize: CGSize {
        didSet {
            Self.defaults.set(Double(windowSize.width), forKey: "windowWidth")
            Self.defaults.set(Double(windowSize.height), forKey: "windowHeight")
        }
    }

    private init() {
        let defaults = Self.defaults
        let width = defaults.double(forKey: "windowWidth"), height = defaults.double(forKey: "windowHeight")
        windowSize = width == 0 || height == 0 ? WindowSizeKeeper.initialSize
            : CGSize(width: max(width, WindowSizeKeeper.minimumSize.width), height: max(height, WindowSizeKeeper.minimumSize.height))
        typeface = Typeface(rawValue: defaults.string(forKey: "typeface") ?? "") ?? .sans
        if defaults.object(forKey: "customFontFamily") == nil && defaults.object(forKey: "typeface") == nil {
            customFontFamily = Self.defaultFontFamilyIfInstalled                 // never chosen: the default
        } else {
            customFontFamily = defaults.string(forKey: "customFontFamily").flatMap {
                NSFontManager.shared.availableFontFamilies.contains($0) ? $0 : nil   // font since uninstalled
            }
        }
        let size = defaults.double(forKey: "textSize")
        textSize = size == 0 ? Self.defaultTextSize : min(max(CGFloat(size), Self.minTextSize), Self.maxTextSize)
        bodyWeight = BodyWeight(rawValue: defaults.string(forKey: "bodyWeight") ?? "") ?? .light
        lineSpacing = LineSpacing(rawValue: defaults.string(forKey: "lineSpacing") ?? "") ?? .normal
        blockWidth = BlockWidth(rawValue: defaults.string(forKey: "blockWidth") ?? "") ?? .medium
        typewriterScrolling = defaults.bool(forKey: "typewriterScrolling")
        allowsAIAccess = defaults.bool(forKey: "allowsClaudeAccess")
        allowsAIVersions = defaults.bool(forKey: "allowsAIVersions")
        showsMarkdownMarkers = defaults.bool(forKey: "showsMarkdownMarkers")
        showsShortcutHints = defaults.object(forKey: "showsShortcutHints") as? Bool ?? true
        referenceDisplay = ReferenceDisplay(rawValue: defaults.string(forKey: "referenceDisplay") ?? "") ?? .whileEditing
        focusDimming = FocusDimming(rawValue: defaults.string(forKey: "focusDimming") ?? "") ?? .medium
        themeFamily = ThemeFamily(rawValue: defaults.string(forKey: "themeFamily") ?? "") ?? .warm
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .light
        usesSystemAccent = defaults.bool(forKey: "usesSystemAccent")
        Theme.family = themeFamily
        Theme.usesSystemAccent = usesSystemAccent
    }

    var textStyle: TextStyle {
        TextStyle(typeface: typeface, size: textSize, showsMarkers: showsMarkdownMarkers,
                  customFamily: customFontFamily, weight: bodyWeight, lineSpacing: lineSpacing, blockWidth: blockWidth,
                  theme: themeFamily, systemAccent: usesSystemAccent)
    }

    /// Picks a built-in typeface (clears any custom family).
    func choose(_ typeface: Typeface) {
        customFontFamily = nil
        self.typeface = typeface
    }

    /// Name shown for the current font.
    var fontDisplayName: String { customFontFamily ?? typeface.displayName }

    /// Restores every text setting to its default.
    func resetTextSettings() {
        typeface = .sans                                   // fallback if Charter is missing
        customFontFamily = Self.defaultFontFamilyIfInstalled
        textSize = Self.defaultTextSize
        bodyWeight = .light
        lineSpacing = .normal
        blockWidth = .medium
    }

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
    /// An installed font family that replaces `typeface` when set.
    var customFamily: String? = nil
    var weight: BodyWeight = .light
    var lineSpacing: LineSpacing = .normal
    var blockWidth: BlockWidth = .medium
    /// Not used for layout: a theme change makes the style differ, so the canvas and
    /// read mode restyle and redraw everything in the new colours.
    var theme: ThemeFamily = .warm
    var systemAccent = false
    /// Chapter headings: larger, in the bold weight, tighter lines.
    private(set) var isHeading = false

    /// The style of chapter titles that goes with this body style.
    var chapterHeading: TextStyle {
        var heading = TextStyle(typeface: typeface, size: (size * 1.5).rounded(), showsMarkers: showsMarkers,
                                customFamily: customFamily, weight: weight, lineSpacing: .compact,
                                blockWidth: blockWidth, theme: theme, systemAccent: systemAccent)
        heading.isHeading = true
        return heading
    }

    func makeFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if let customFamily, let font = Self.font(family: customFamily, size: size, weight: weight) {
            return font
        }
        return typeface.font(size: size, weight: weight)
    }

    /// The family's member closest to `weight` (falls back to its regular face).
    static func font(family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: weight],
        ])
        if let font = NSFont(descriptor: descriptor, size: size), font.familyName == family { return font }
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
    }

    var font: NSFont { makeFont(size: size, weight: isHeading ? weight.bold : weight.body) }
    var boldFont: NSFont { makeFont(size: size, weight: weight.bold) }
    var italicFont: NSFont { font.withTraits(.italic) }
    var boldItalicFont: NSFont { boldFont.withTraits(.italic) }

    /// 1.5× the font size by default (SPEC §6); Settings ▸ Text ▸ Line spacing.
    var lineHeight: CGFloat { (size * lineSpacing.multiplier).rounded() }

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

    /// Column width for the chosen characters per line (about 66 by default);
    /// effectively unlimited for `.full` (the canvas clamps it to the window).
    var columnWidth: CGFloat {
        guard let characters = blockWidth.characters else { return .greatestFiniteMagnitude }
        let sample = "the quick brown fox jumps over the lazy dog, Příliš žluťoučký kůň"
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return (width / CGFloat(sample.count) * CGFloat(characters)).rounded()
    }

    var baseAttributes: [NSAttributedString.Key: Any] { attributes(color: Theme.ink) }

    /// Hidden markers: a vanishingly small, transparent glyph (the characters stay in the text).
    var hiddenMarkerFont: NSFont { makeFont(size: 0.1, weight: weight.body) }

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
