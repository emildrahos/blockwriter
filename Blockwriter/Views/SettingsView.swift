import AppKit
import SwiftUI

/// Blockwriter ▸ Settings… (⌘,): app-wide preferences (SPEC §11).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Text", systemImage: "textformat") { TextSettingsView() }
            Tab("Editor", systemImage: "square.and.pencil") { EditorSettingsView() }
        }
        .frame(width: 520)
        .preferredColorScheme(.light)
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
        (Text("The harbour was grey that morning. She counted the ")
            + Text("boats").font(Font(style.boldFont as CTFont))
            + Text(" twice, and nobody came to the pier. ")
            + Text("Příliš žluťoučký kůň úpěl ďábelské ódy.").font(Font(style.italicFont as CTFont)))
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
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
