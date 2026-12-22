import AppKit
import SwiftUI
import WritingCore

/// Colour family (Settings ▸ Appearance ▸ Theme). Each has a light and a dark palette.
nonisolated enum ThemeFamily: String, CaseIterable, Identifiable, Sendable {
    case warm, neutral
    var id: String { rawValue }
    var displayName: String { self == .warm ? "Warm" : "Neutral" }
}

/// Light, dark, or follow the system (Settings ▸ Appearance ▸ Mode).
enum AppearanceMode: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Match System"
        }
    }
    /// `nil` follows the system.
    var appearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
    }
}

/// Every colour token of one theme family in one mode (SPEC §6, §11).
nonisolated struct Palette: Sendable {
    var paper, paperRaised, paperSunken: UInt32
    var blockFill, activeBlockFill, activeBlockStroke: UInt32
    var ink, inkSecondary, inkFaint, hairline: UInt32
    /// `nil`: the system accent colour.
    var accent: UInt32?
    /// `nil`: the system text selection colour.
    var selection: UInt32?
    var findMatch, findCurrent: UInt32

    static let warmLight = Palette(
        paper: 0xFAF6EE, paperRaised: 0xFDFBF6, paperSunken: 0xF3EDE2,
        blockFill: 0xF3EDE2, activeBlockFill: 0xFFFFFF, activeBlockStroke: 0xE2D8C7,
        ink: 0x2A2723, inkSecondary: 0x6F675C, inkFaint: 0xA39A8C, hairline: 0xE8E0D2,
        accent: 0xB0703F, selection: 0xEBDCC6, findMatch: 0xF2E3B8, findCurrent: 0xE9C46A)

    /// Warm paper at night: a clearly brown page (never black), blocks a step lighter,
    /// ink like old paper rather than white.
    static let warmDark = Palette(
        paper: 0x221D18, paperRaised: 0x2C2620, paperSunken: 0x1B1814,
        blockFill: 0x2D2721, activeBlockFill: 0x362F28, activeBlockStroke: 0x5A4D40,
        ink: 0xE2D8C8, inkSecondary: 0xB3A794, inkFaint: 0x867B6C, hairline: 0x3E362E,
        accent: 0xD08B57, selection: 0x5E4934, findMatch: 0x5E4C22, findCurrent: 0x8F6F25)

    /// Neutral greys like Notes: a quiet graphite accent, the system selection colour.
    static let neutralLight = Palette(
        paper: 0xFFFFFF, paperRaised: 0xFFFFFF, paperSunken: 0xF5F5F7,
        blockFill: 0xF4F4F5, activeBlockFill: 0xFFFFFF, activeBlockStroke: 0xD8D8DC,
        ink: 0x1D1D1F, inkSecondary: 0x6E6E73, inkFaint: 0xA1A1A6, hairline: 0xE5E5EA,
        accent: 0x76767C, selection: nil, findMatch: 0xF7E7A8, findCurrent: 0xF2C94C)

    /// Charcoal page, blocks a step lighter, soft (not white) ink.
    static let neutralDark = Palette(
        paper: 0x1C1C1E, paperRaised: 0x2C2C2E, paperSunken: 0x161618,
        blockFill: 0x2A2A2D, activeBlockFill: 0x333336, activeBlockStroke: 0x5A5A5E,
        ink: 0xDCDCDF, inkSecondary: 0xA0A0A5, inkFaint: 0x77777C, hairline: 0x3A3A3C,
        accent: 0x9C9CA2, selection: nil, findMatch: 0x5A4E1C, findCurrent: 0x8C7520)

    static func of(_ family: ThemeFamily, dark: Bool) -> Palette {
        switch (family, dark) {
        case (.warm, false): .warmLight
        case (.warm, true): .warmDark
        case (.neutral, false): .neutralLight
        case (.neutral, true): .neutralDark
        }
    }
}

/// Colour tokens (SPEC §6). Each is a dynamic colour: it resolves against the current
/// theme family and the drawing appearance (light or dark) every time it is used.
enum Theme {
    /// Mirrors `Preferences.themeFamily` / `usesSystemAccent`; read while drawing.
    nonisolated(unsafe) static var family: ThemeFamily = .warm
    nonisolated(unsafe) static var usesSystemAccent = false

    nonisolated static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private static func token(_ pick: @escaping @Sendable (Palette) -> UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(hex: pick(Palette.of(Theme.family, dark: Theme.isDark(appearance))))
        }
    }

    static let paper = token { $0.paper }
    static let paperRaised = token { $0.paperRaised }
    static let paperSunken = token { $0.paperSunken }
    /// Background of every block that is not being edited.
    static let blockFill = token { $0.blockFill }
    /// Background and outline of the block holding the cursor.
    static let activeBlockFill = token { $0.activeBlockFill }
    static let activeBlockStroke = token { $0.activeBlockStroke }
    static let ink = token { $0.ink }
    static let inkSecondary = token { $0.inkSecondary }
    static let inkFaint = token { $0.inkFaint }
    static let hairline = token { $0.hairline }
    static let accent = NSColor(name: nil) { appearance in
        let palette = Palette.of(Theme.family, dark: Theme.isDark(appearance))
        guard !Theme.usesSystemAccent, let hex = palette.accent else { return .controlAccentColor }
        return NSColor(hex: hex)
    }
    static let selection = NSColor(name: nil) { appearance in
        let palette = Palette.of(Theme.family, dark: Theme.isDark(appearance))
        guard let hex = palette.selection else { return .selectedTextBackgroundColor }
        return NSColor(hex: hex)
    }
    /// Find (SPEC §5.17): every match, and the current one.
    static let findMatch = token { $0.findMatch }
    static let findCurrent = token { $0.findCurrent }

    static func label(_ label: BlockLabel) -> NSColor {
        switch label {
        case .sage: NSColor(hex: 0x8FA382)
        case .clay: NSColor(hex: 0xC08A6E)
        case .ochre: NSColor(hex: 0xC7A25A)
        case .slate: NSColor(hex: 0x7F8C99)
        case .plum: NSColor(hex: 0x9A7C92)
        case .sand: NSColor(hex: 0xC9B99A)
        }
    }
}

extension NSColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// SwiftUI versions of the tokens. Each read builds a colour bound to the current theme
/// family (and reads `Preferences`, so views re-render on a change): reusing one dynamic
/// `NSColor` let SwiftUI keep the colour it had resolved for the previous theme.
/// Light/dark still resolves dynamically from the environment.
extension Color {
    /// `token` (the property's name) must be part of the colour's name: named dynamic colours
    /// with the same name are equal, and SwiftUI skips an update between equal colours.
    private static func themed(token: String = #function, _ pick: @escaping @Sendable (Palette, Bool) -> NSColor) -> Color {
        let family = Preferences.shared.themeFamily
        let systemAccent = Preferences.shared.usesSystemAccent
        return Color(nsColor: NSColor(name: "\(token)-\(family.rawValue)-\(systemAccent)") { appearance in
            pick(Palette.of(family, dark: Theme.isDark(appearance)), systemAccent)
        })
    }

    private static func themed(token: String = #function, _ hex: @escaping @Sendable (Palette) -> UInt32) -> Color {
        themed(token: token) { palette, _ in NSColor(hex: hex(palette)) }
    }

    static var paper: Color { themed { $0.paper } }
    static var paperRaised: Color { themed { $0.paperRaised } }
    static var paperSunken: Color { themed { $0.paperSunken } }
    static var ink: Color { themed { $0.ink } }
    static var inkSecondary: Color { themed { $0.inkSecondary } }
    static var inkFaint: Color { themed { $0.inkFaint } }
    static var hairline: Color { themed { $0.hairline } }
    static var blockFill: Color { themed { $0.blockFill } }
    static var activeBlockFill: Color { themed { $0.activeBlockFill } }
    static var activeBlockStroke: Color { themed { $0.activeBlockStroke } }
    static var accent: Color {
        themed { palette, systemAccent in
            guard !systemAccent, let hex = palette.accent else { return .controlAccentColor }
            return NSColor(hex: hex)
        }
    }
}
