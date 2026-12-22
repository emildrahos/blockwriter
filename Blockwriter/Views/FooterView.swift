import SwiftUI
import WritingCore

/// One quiet line of statistics (SPEC §4, §5.11). Clicking the character count
/// toggles between with and without spaces.
struct FooterView: View {
    let store: DocumentStore
    @AppStorage("footerCharactersWithoutSpaces") private var withoutSpaces = false

    var body: some View {
        // Relative values ("2 min ago", elapsed days) refresh every minute.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let stats = store.statistics
            HStack(spacing: 0) {
                Text(FooterText.counts(stats))
                Text(" · ")
                Button {
                    withoutSpaces.toggle()
                } label: {
                    Text(FooterText.characters(stats, withoutSpaces: withoutSpaces))
                }
                .buttonStyle(.plain)
                .help(withoutSpaces ? "Characters without spaces (click for with spaces)"
                                    : "Characters with spaces (click for without spaces)")
                ForEach(FooterText.time(stats, now: context.date), id: \.self) { part in
                    Text(" · ")
                    Text(part)
                }
                Spacer(minLength: 12)
                let save = FooterText.save(store.saveStatus, now: context.date)
                let toCheck = store.blocksToReview.count
                if toCheck > 0, !store.isReadOnly {
                    Button(FooterText.toCheck(toCheck)) { store.stepReview(by: 1) }
                        .buttonStyle(.plain)
                        .help("Go to the next one (⌥⌘→). Keep or reject it with ✓ ✕ in the margin.")
                        .fixedSize()
                    if AIAccess.shared.status == .on || save != nil || !Preferences.shared.showsShortcutHints { Text(" · ") }
                }
                if AIAccess.shared.status == .on {
                    Text(FooterText.aiAccess(canAddVersions: Preferences.shared.allowsAIVersions))
                        .help("Connected AI apps can use the open documents. Turn this off in Settings ▸ AI Access.")
                        .fixedSize()
                    if save != nil || !Preferences.shared.showsShortcutHints { Text(" · ") }
                }
                if !Preferences.shared.showsShortcutHints {
                    Button(FooterText.showShortcuts) { Preferences.shared.showsShortcutHints = true }
                        .buttonStyle(.plain)
                        .help("Show the shortcuts available right now")
                        .fixedSize()
                    if save != nil { Text(" · ") }
                }
                if let save {
                    Text(save)
                        .foregroundStyle(FooterText.needsAttention(store.saveStatus) ? Color.ink : Color.inkSecondary)
                        .help(FooterText.saveHelp(store.saveStatus))
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(Color.inkSecondary)
        .padding(.horizontal, 14)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }
}

/// Footer and inspector wording, kept in one place.
@MainActor
enum FooterText {
    /// Shown while the shortcuts panel is hidden: how to get it back.
    static let showShortcuts = "Shortcuts ⇧⌘K"
    /// Shown while AI apps can read the open documents.
    static func aiAccess(canAddVersions: Bool) -> String { canAddVersions ? "AI can add versions" : "AI can read" }

    static func toCheck(_ n: Int) -> String { plural(n, "AI version", "AI versions") + " to check" }

    static func plural(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n.formatted()) \(n == 1 ? one : many)"
    }

    static func counts(_ s: DocumentStatistics) -> String {
        "\(plural(s.blocks, "block", "blocks")) · \(plural(s.finalCopy.words, "word", "words"))"
    }

    static func characters(_ s: DocumentStatistics, withoutSpaces: Bool) -> String {
        withoutSpaces
            ? plural(s.finalCopy.charactersWithoutSpaces, "character", "characters") + " without spaces"
            : plural(s.finalCopy.characters, "character", "characters")
    }

    static func elapsed(_ s: DocumentStatistics, now: Date) -> String? {
        s.elapsedDays(now: now).map { $0 == 0 ? "first day" : plural($0, "day", "days") }
    }

    /// Save state, right-aligned: "Saved 12:41", "Unsaved changes", "Saving…".
    static func save(_ status: SaveStatus, now: Date) -> String? {
        switch status {
        case .unknown: nil
        case .notSavedYet: "Not saved yet · ⌘S"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving…"
        case .failed: "Couldn't save · ⌘S"
        case .readOnly: "Read-only"
        case .saved(let date):
            Calendar.current.isDate(date, inSameDayAs: now)
                ? "Saved \(date.formatted(date: .omitted, time: .shortened))"
                : "Saved \(date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))"
        }
    }

    static func needsAttention(_ status: SaveStatus) -> Bool {
        switch status {
        case .unsaved, .failed: true
        default: false
        }
    }

    static func saveHelp(_ status: SaveStatus) -> String {
        switch status {
        case .notSavedYet: "This document has no file yet. Choose File ▸ Save… (⌘S) to pick where it goes; after that it saves automatically."
        case .unsaved, .saving: "Changes are saved automatically a moment after you stop typing."
        case .failed(let reason): "\(reason) Blockwriter keeps trying; File ▸ Save (⌘S) shows what you can do."
        case .readOnly: "Written by a newer version of Blockwriter; it can't be saved here."
        default: "Changes are saved automatically."
        }
    }

    /// "Started 14 Nov", "26 days", "7 h 40 min writing", "last edit 2 h ago".
    static func time(_ s: DocumentStatistics, now: Date) -> [String] {
        guard let started = s.started else { return [] }
        var parts = ["Started \(started.formatted(.dateTime.day().month(.abbreviated)))"]
        if let elapsed = elapsed(s, now: now) { parts.append(elapsed) }
        if s.writingSeconds >= 60 { parts.append("\(Formatters.duration(s.writingSeconds)) writing") }
        if let last = s.lastEdit { parts.append("last edit \(Formatters.relative(last, now: now))") }
        return parts
    }
}
