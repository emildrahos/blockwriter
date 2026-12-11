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
                Text("Block")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                if let block = store.focusedBlock {
                    BlockVersionsSection(store: store, block: block)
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
        .background { Color.paperSunken.ignoresSafeArea(edges: .top) }   // up under the toolbar
    }
}

private struct BlockVersionsSection: View {
    let store: DocumentStore
    let block: Block

    private var editable: Bool { !store.isReadOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(block.versions.sorted { $0.number > $1.number }) { version in
                VersionRow(version: version,
                           basedOn: version.basedOnVersionID.flatMap { block.version(id: $0)?.number },
                           isCurrent: version.id == block.currentVersionID,
                           isReference: block.versions.count > 1 && block.referenceVersion?.id == version.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard editable else { return }
                        store.switchVersion(blockID: block.id, to: version.id)
                    }
                    .help(version.id == block.currentVersionID ? "Current version" : "Make v\(version.number) current")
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
                .fill(isCurrent ? Color.white : Color.clear)
                .stroke(isCurrent ? Color(nsColor: Theme.activeBlockStroke) : Color.hairline, lineWidth: 1)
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
                    .help("Words across all versions of all blocks, including parked and trashed ones.")
                row("Versions", s.versionCount.formatted())
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.inkFaint)
            Text(value).foregroundStyle(Color.inkSecondary).monospacedDigit()
        }
        .font(.system(size: 12))
    }
}
