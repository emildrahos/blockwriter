import AppKit
import SwiftUI
import WritingCore

/// The inspector (SPEC §4, ⌥⌘I). Block section: the focused block's versions
/// with timestamps and reference settings (note and label arrive in M5).
/// Document section: full statistics (SPEC §5.11).
struct InspectorView: View {
    let store: DocumentStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(store.isFocusedBlockChapter ? "Chapter" : "Block")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                if let block = store.focusedBlock {
                    if block.isChapter {
                        ChapterSection(store: store, block: block)
                    } else {
                        BlockVersionsSection(store: store, block: block)
                    }
                    Divider().padding(.vertical, 4)
                    BlockMetaSection(store: store, block: block)
                } else {
                    Text("No block selected")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkFaint)
                }

                Divider().padding(.vertical, 6)
                Text("Document")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                DocumentStatsSection(store: store)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }
}

/// A chapter's title and size, in place of the versions.
private struct ChapterSection: View {
    let store: DocumentStore
    let block: Block

    var body: some View {
        let texts = (store.document.chapterRange(headingID: block.id) ?? 0..<0).dropFirst()
            .map { store.document.blocks[$0] }.filter { !$0.currentVersion.text.allSatisfy(\.isWhitespace) }
        let words = texts.reduce(0) { $0 + store.counts($1.currentVersion).words }
        VStack(alignment: .leading, spacing: 3) {
            Text(block.outlineTitle.isEmpty ? "Untitled chapter" : block.outlineTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ink)
            Text(FooterText.plural(texts.count, "block", "blocks") + " · " + FooterText.plural(words, "word", "words"))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Color.inkSecondary)
        }
    }
}

private struct BlockVersionsSection: View {
    let store: DocumentStore
    let block: Block

    private var editable: Bool { !store.isReadOnly }
    @AppStorage("inspectorShowsOtherVersions") private var showsOtherVersions = false

    private func basedOn(_ version: Version) -> Int? {
        version.basedOnVersionID.flatMap { block.version(id: $0)?.number }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The current version in full; the others on one line each, collapsed by default.
            VersionRow(version: block.currentVersion,
                       basedOn: basedOn(block.currentVersion),
                       isCurrent: true,
                       isReference: false)
                .help("Current version")

            let others = block.versions.filter { $0.id != block.currentVersionID }.sorted { $0.number > $1.number }
            if !others.isEmpty {
                DisclosureGroup(isExpanded: $showsOtherVersions) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(others) { version in
                            CompactVersionRow(version: version,
                                              basedOn: basedOn(version),
                                              isReference: block.referenceVersion?.id == version.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard editable else { return }
                                    store.switchVersion(blockID: block.id, to: version.id)
                                }
                                .help("Make v\(version.number) current")
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(others.count == 1 ? "1 other version" : "\(others.count) other versions")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkSecondary)
                }
            }

            HStack(spacing: 8) {
                Button("New Blank") { store.newVersion(.blank, blockID: block.id) }
                Button("Duplicate") { store.newVersion(.duplicate, blockID: block.id) }
            }
            .controlSize(.small)
            .disabled(!editable || block.currentVersion.isPristineEmpty)
            .padding(.top, 2)

            if block.versions.count > 1 {
                Divider().padding(.vertical, 4)
                Toggle("Show reference", isOn: Binding(
                    get: { block.showsReference },
                    set: { _ in store.toggleReference(blockID: block.id) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .disabled(!editable)
                if store.document.settings.hideAllReferences {
                    Text("All references are hidden (⇧⌥⌘R).")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkFaint)
                }
                HStack {
                    Text("Reference")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkSecondary)
                    Spacer()
                    Menu {
                        ReferencePicker(store: store, block: block)
                    } label: {
                        Text(referenceTitle)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!editable)
                }
            }
        }
    }

    private var referenceTitle: String {
        let number = block.referenceVersion?.number
        if block.referenceVersionID == nil { return number.map { "Automatic (v\($0))" } ?? "Automatic" }
        return number.map { "v\($0)" } ?? "—"
    }
}

/// Marks a version added by an AI app.
private struct AITag: View {
    var body: some View {
        Text("AI")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.inkSecondary)
            .help("Added by an AI app")
    }
}

/// A non-current version in one line: number, words, lineage, reference tag.
private struct CompactVersionRow: View {
    let version: Version
    let basedOn: Int?
    let isReference: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Text("v\(version.number)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.ink)
            Text(TextStats.wordCount(version.text) == 1 ? "1 word" : "\(TextStats.wordCount(version.text)) words")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.inkSecondary)
            if version.isAI { AITag() }
            if isReference {
                Text("reference")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.inkFaint)
            }
            Spacer(minLength: 4)
            if let basedOn {
                Text("from v\(basedOn)")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.inkFaint)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Color.hairline.opacity(0.7) : .clear))
        .onHover { isHovered = $0 }
    }
}

private struct VersionRow: View {
    let version: Version
    let basedOn: Int?
    let isCurrent: Bool
    let isReference: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("v\(version.number)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.ink)
                if isCurrent {
                    Circle().fill(Color.accent).frame(width: 6, height: 6)
                        .accessibilityLabel("current")
                }
                if version.isAI { AITag() }
                if isReference {
                    Text("reference")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.inkFaint)
                }
                Spacer(minLength: 4)
                if let basedOn {
                    Text("from v\(basedOn)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.inkFaint)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                row("Words", "\(TextStats.wordCount(version.text))")
                row("Created", Formatters.dateTime(version.createdAt))
                row("First edited", version.firstEditedAt.map(Formatters.dateTime) ?? "—")
                row("Last edited", version.lastEditedAt.map { Formatters.relative($0) } ?? "—")
                row("Writing time", Formatters.duration(version.activeWritingSeconds))
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isCurrent ? Color.activeBlockFill : Color.clear)
                .stroke(isCurrent ? Color.activeBlockStroke : Color.hairline, lineWidth: 1)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.inkFaint)
            Text(value).foregroundStyle(Color.inkSecondary)
        }
        .font(.system(size: 11))
    }
}

/// Automatic + every non-current version, as a checkmarked menu (Version menu and inspector).
struct ReferencePicker: View {
    let store: DocumentStore
    let block: Block

    var body: some View {
        Picker("Reference", selection: Binding<UUID?>(
            get: { block.referenceVersionID },
            set: { store.pinReference($0, blockID: block.id) }
        )) {
            Text(automaticTitle).tag(UUID?.none)
            ForEach(block.versions.sorted { $0.number > $1.number }.filter { $0.id != block.currentVersionID }) { version in
                Text("v\(version.number)").tag(UUID?.some(version.id))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    private var automaticTitle: String {
        var automatic = block
        automatic.referenceVersionID = nil
        return automatic.referenceVersion.map { "Automatic (v\($0.number))" } ?? "Automatic"
    }
}

/// Full document statistics (SPEC §5.11), including the secondary ones.
private struct DocumentStatsSection: View {
    let store: DocumentStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let s = store.statistics
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                if s.chapters > 0 { row("Chapters", s.chapters.formatted()) }
                row("Blocks", s.blocks.formatted())
                row("Words", s.finalCopy.words.formatted())
                row("Characters", s.finalCopy.characters.formatted())
                row("Without spaces", s.finalCopy.charactersWithoutSpaces.formatted())
                row("Started", s.started.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                row("Elapsed", FooterText.elapsed(s, now: context.date) ?? "—")
                row("Last edit", s.lastEdit.map { Formatters.relative($0, now: context.date) } ?? "—")
                row("Writing time", Formatters.duration(s.writingSeconds))
                Divider().gridCellUnsizedAxes(.horizontal)
                row("Written in total", FooterText.plural(s.writtenInTotal, "word", "words"))
                    .help("Words across all versions of all blocks, including parked and trashed ones. AI versions are left out.")
                row("Versions", s.versionCount.formatted())
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.inkFaint)
            // Flexible value column: the grid (and its divider) spans the panel.
            Text(value).foregroundStyle(Color.inkSecondary).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
    }
}

/// Label picker and private note (SPEC §5.8).
private struct BlockMetaSection: View {
    let store: DocumentStore
    let block: Block

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("Label")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSecondary)
                Spacer()
                LabelSwatch(color: nil, selected: block.label == nil) { store.setLabel(nil, blockID: block.id) }
                ForEach(BlockLabel.allCases, id: \.self) { label in
                    LabelSwatch(color: Color(nsColor: Theme.label(label)), selected: block.label == label) {
                        store.setLabel(label, blockID: block.id)
                    }
                    .help(label.rawValue.capitalized)
                }
            }
            .disabled(store.isReadOnly)

            Text("Note")
                .font(.system(size: 12))
                .foregroundStyle(Color.inkSecondary)
            NoteEditor(text: block.note, editable: !store.isReadOnly) { note in
                store.userEditedNote(note, blockID: block.id)
            }
            .id(block.id)
            .frame(minHeight: 90)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.activeBlockFill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.hairline, lineWidth: 1))
            Text("Private: never exported or counted.")
                .font(.system(size: 10))
                .foregroundStyle(Color.inkFaint)
        }
    }
}

private struct LabelSwatch: View {
    let color: Color?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if let color {
                    Circle().fill(color)
                } else {
                    Circle().strokeBorder(Color.inkFaint, lineWidth: 1)
                    Rectangle().fill(Color.inkFaint).frame(width: 1, height: 10).rotationEffect(.degrees(45))
                }
            }
            .frame(width: 13, height: 13)
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? Color.ink.opacity(0.6) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color == nil ? "No label" : "Label")
    }
}

/// Plain-text note editor: the same configured `NSTextView` as blocks (no spell
/// check or substitutions), undo owned by the store.
private struct NoteEditor: NSViewRepresentable {
    let text: String
    let editable: Bool
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = BlockTextView.make()
        textView.font = NSFont.systemFont(ofSize: 12)
        textView.textColor = Theme.ink
        textView.typingAttributes = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.ink]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = context.coordinator
        textView.string = text
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.isEditable = editable
        if textView.string != text { textView.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        init(onChange: @escaping (String) -> Void) { self.onChange = onChange }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            onChange(textView.string)
        }
    }
}
