import AppKit
import SwiftUI
import WritingCore

/// Colour tokens from SPEC §6. Light mode only.
enum Theme {
    static let paper = NSColor(hex: 0xFAF6EE)
    static let paperRaised = NSColor(hex: 0xFDFBF6)
    static let paperSunken = NSColor(hex: 0xF3EDE2)
    static let activeBlockTint = NSColor(hex: 0xF5EFE3)
    /// Background of every block that is not being edited.
    static let blockFill = NSColor(hex: 0xF3EDE2)
    /// Background and outline of the block holding the cursor.
    static let activeBlockFill = NSColor.white
    static let activeBlockStroke = NSColor(hex: 0xE2D8C7)
    static let ink = NSColor(hex: 0x2A2723)
    static let inkSecondary = NSColor(hex: 0x6F675C)
    static let inkFaint = NSColor(hex: 0xA39A8C)
    static let hairline = NSColor(hex: 0xE8E0D2)
    static let accent = NSColor(hex: 0xB0703F)
    static let selection = NSColor(hex: 0xEBDCC6)
    /// Find (SPEC §5.17): every match, and the current one.
    static let findMatch = NSColor(hex: 0xF2E3B8)
    static let findCurrent = NSColor(hex: 0xE9C46A)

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
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    static let paper = Color(nsColor: Theme.paper)
    static let paperRaised = Color(nsColor: Theme.paperRaised)
    static let paperSunken = Color(nsColor: Theme.paperSunken)
    static let ink = Color(nsColor: Theme.ink)
    static let inkSecondary = Color(nsColor: Theme.inkSecondary)
    static let inkFaint = Color(nsColor: Theme.inkFaint)
    static let hairline = Color(nsColor: Theme.hairline)
    static let accent = Color(nsColor: Theme.accent)
}
