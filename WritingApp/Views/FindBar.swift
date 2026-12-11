import SwiftUI
import WritingCore

/// The find bar over the canvas (SPEC §5.17, §11): one field searching the current
/// versions of active and parked blocks. Return = next, ⇧Return = previous, Esc = done.
struct FindBar: View {
    @Bindable var store: DocumentStore
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.inkFaint)
            TextField("Find in document", text: $store.findQuery)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($fieldFocused)
                .onSubmit { store.findNext() }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    store.findPrevious()
                    return .handled
                }
                .onExitCommand { store.closeFind() }
            Text(FindBar.status(query: store.findQuery, count: store.findMatches.count, position: store.findCurrentPosition))
                .font(.system(size: 11))
                .foregroundStyle(Color.inkFaint)
                .monospacedDigit()
                .fixedSize()
            HStack(spacing: 2) {
                Button { store.findPrevious() } label: { Image(systemName: "chevron.up") }
                    .help("Previous Match (⇧⌘G)")
                Button { store.findNext() } label: { Image(systemName: "chevron.down") }
                    .help("Next Match (⌘G)")
            }
            .buttonStyle(.borderless)
            .disabled(store.findMatches.isEmpty)
            Button("Done") { store.closeFind() }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.inkSecondary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.paperRaised))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .frame(maxWidth: 520)
        .padding(.top, 10)
        .padding(.horizontal, 24)
        .onAppear { fieldFocused = true }
        .onChange(of: store.findFieldFocusToken) { fieldFocused = true }
    }

    static func status(query: String, count: Int, position: Int?) -> String {
        guard !query.isEmpty else { return "" }
        if count == 0 { return "No matches" }
        if let position { return "\(position) of \(count)" }
        return count == 1 ? "1 match" : "\(count) matches"
    }
}
