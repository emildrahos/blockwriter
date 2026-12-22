import AppKit
import SwiftUI

/// Blockwriter ▸ Settings… (⌘,): app-wide preferences (SPEC §11).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Text", systemImage: "textformat") { TextSettingsView() }
            Tab("Appearance", systemImage: "paintpalette") { AppearanceSettingsView() }
            Tab("Editor", systemImage: "square.and.pencil") { EditorSettingsView() }
            Tab("AI Access", systemImage: "sparkles") { AISettingsView() }
        }
        .frame(width: 520)
    }
}

struct TextSettingsView: View {
    @Bindable private var prefs = Preferences.shared

    /// Installed families a writer would pick (no hidden system families), sorted.
    static let installedFamilies: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            form
            Button("Restore Defaults") { prefs.resetTextSettings() }
                .padding([.horizontal, .bottom], 20)
        }
    }

    private var form: some View {
        Form {
            Section {
                Picker("Font", selection: fontSelection) {
                    ForEach(Typeface.allCases) { Text($0.displayName).tag(FontSelection.builtIn($0)) }
                    Section("Other Fonts") {
                        ForEach(Self.installedFamilies, id: \.self) { Text($0).tag(FontSelection.family($0)) }
                    }
                }
                LabeledContent("Size") {
                    HStack {
                        Slider(value: $prefs.textSize, in: Preferences.minTextSize...Preferences.maxTextSize, step: 1)
                        Text("\(Int(prefs.textSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Weight", selection: $prefs.bodyWeight) {
                    ForEach(BodyWeight.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Line spacing", selection: $prefs.lineSpacing) {
                    ForEach(LineSpacing.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Block width", selection: $prefs.blockWidth) {
                    ForEach(BlockWidth.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(widthNote).font(.footnote).foregroundStyle(.secondary)
            }
            Section("Preview") {
                TextPreview(style: prefs.textStyle)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var widthNote: String {
        if let characters = prefs.blockWidth.characters {
            return "About \(characters) characters per line. ⌘+ and ⌘− also change the size."
        }
        return "Blocks use the whole width of the window. ⌘+ and ⌘− also change the size."
    }

    enum FontSelection: Hashable {
        case builtIn(Typeface)
        case family(String)
    }

    private var fontSelection: Binding<FontSelection> {
        Binding(
            get: { prefs.customFontFamily.map(FontSelection.family) ?? .builtIn(prefs.typeface) },
            set: {
                switch $0 {
                case .builtIn(let typeface): prefs.choose(typeface)
                case .family(let family): prefs.customFontFamily = family
                }
            })
    }
}

/// A few lines in the current style, including bold and italic.
private struct TextPreview: View {
    let style: TextStyle

    var body: some View {
        let font = style.font
        let natural = font.ascender - font.descender + font.leading
        let bold = Text("boats").font(Font(style.boldFont as CTFont))
        let italic = Text("Příliš žluťoučký kůň úpěl ďábelské ódy.").font(Font(style.italicFont as CTFont))
        Text("The harbour was grey that morning. She counted the \(bold) twice, and nobody came to the pier. \(italic)")
            .font(Font(font as CTFont))
            .lineSpacing(max(0, style.lineHeight - natural))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 8))
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}

struct EditorSettingsView: View {
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Toggle(isOn: $prefs.typewriterScrolling) {
                Text("Typewriter scrolling")
                Text("Keeps the line you're typing in the middle of the window.")
            }
            Toggle(isOn: $prefs.showsMarkdownMarkers) {
                Text("Show Markdown markers")
                Text("Shows the ** and * around bold and italic text instead of hiding them.")
            }
            Toggle(isOn: $prefs.showsShortcutHints) {
                Text("Show available shortcuts")
                Text("A floating panel in the bottom right corner that changes with what you're doing (⇧⌘K).")
            }
            Section {
                Picker(selection: $prefs.referenceDisplay) {
                    ForEach(ReferenceDisplay.allCases) { Text($0.displayName).tag($0) }
                } label: {
                    Text("Show previous version")
                    Text("Under a block that has more than one version. View ▸ Hide All References still hides them per document.")
                }
                Picker(selection: $prefs.focusDimming) {
                    ForEach(FocusDimming.allCases) { Text($0.displayName).tag($0) }
                } label: {
                    Text("Focus mode dimming")
                    Text("How faint the other blocks get in focus mode.")
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct AppearanceSettingsView: View {
    @Bindable private var prefs = Preferences.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section {
                LabeledContent("Theme") {
                    HStack(spacing: 14) {
                        ForEach(ThemeFamily.allCases) { family in
                            ThemeCard(family: family, dark: colorScheme == .dark,
                                      selected: prefs.themeFamily == family) { prefs.themeFamily = family }
                        }
                    }
                }
                Picker("Mode", selection: $prefs.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $prefs.usesSystemAccent) {
                    Text("Use system accent colour")
                    Text("For the selected block's outline, the version dot and drop marks.")
                }
            } footer: {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var note: String {
        switch prefs.themeFamily {
        case .warm: "Warm paper tones. In dark mode, a dark brown-grey page with paper-coloured text."
        case .neutral: "Neutral greys like Notes, with a quiet graphite accent."
        }
    }
}

/// A small page with two blocks in the family's colours (for the current mode).
private struct ThemeCard: View {
    let family: ThemeFamily
    let dark: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let palette = Palette.of(family, dark: dark)
        let accent = palette.accent.map { Color(nsColor: NSColor(hex: $0)) } ?? Color.accentColor
        Button(action: action) {
            VStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    block(palette, fill: palette.activeBlockFill, stroke: palette.activeBlockStroke, lines: [0.9, 0.6])
                    block(palette, fill: palette.blockFill, stroke: nil, lines: [0.8, 0.5])
                }
                .padding(8)
                .frame(width: 96, height: 66)
                .background(hex(palette.paper), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(selected ? accent : Color.secondary.opacity(0.25), lineWidth: selected ? 2.5 : 1))
                Text(family.displayName)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(family.displayName) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func block(_ palette: Palette, fill: UInt32, stroke: UInt32?, lines: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines.indices, id: \.self) { i in
                Capsule().fill(hex(palette.inkFaint)).frame(width: 64 * lines[i], height: 3)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hex(fill), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(stroke.map(hex) ?? .clear, lineWidth: 1))
    }

    private func hex(_ value: UInt32) -> Color { Color(nsColor: NSColor(hex: value)) }
}

/// Letting AI apps read the open documents (SPEC §11, AI access).
struct AISettingsView: View {
    @Bindable private var prefs = Preferences.shared
    @State private var copied = false
    private let access = AIAccess.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $prefs.allowsAIAccess) {
                    Text("Let AI apps read open documents")
                    Text("An AI app you connect can read the text and all versions of the blocks, and see which block is selected. Your private notes and the Trash are left out.")
                }
                Toggle(isOn: $prefs.allowsAIVersions) {
                    Text("Let AI apps add versions and blocks")
                    Text("Changes come as new versions of your blocks, or as new blocks, marked AI. You keep or reject each with ✓ ✕, and your own text is never lost. AI apps can't delete, replace or move anything.")
                }
                .disabled(!prefs.allowsAIAccess)
                if case .failed(let reason) = access.status {
                    Label(reason, systemImage: "exclamationmark.triangle")
                }
            }
            Section {
                LabeledContent {
                    Button("Add to Claude Desktop…") { AIAccess.addToClaudeDesktop() }
                        .disabled(AIAccess.claudeApp == nil)
                } label: {
                    Text("Claude")
                    Text(AIAccess.claudeApp == nil ? "Install the Claude desktop app first."
                                                   : "Needed once. Claude asks you to install the Blockwriter extension.")
                }
                LabeledContent {
                    Button(copied ? "Copied" : "Copy Setup") {
                        AIAccess.copySetup()
                        copied = true
                    }
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Text("Other apps")
                    Text("For apps on this Mac that can start a local MCP server. Paste it into the app's MCP settings; some want only the path in it.")
                }
            } header: {
                Text("Connect")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !AIAccess.isInApplications() {
                        Text("Move Blockwriter to the Applications folder first, or AI apps may not find it.")
                    }
                    Text("What an AI app reads usually goes to the company behind it: to Anthropic with Claude. While this is on, any app you have connected can read your open documents.")
                }
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
