import SwiftUI
import WritingCore

/// The bar over the canvas for checking AI versions one by one (SPEC §11, AI access). It sits in
/// the find bar's place, never takes the keyboard, and leaves when nothing is left to check.
struct ReviewBar: View {
    let store: DocumentStore

    var body: some View {
        let count = store.blocksToReview.count
        let position = store.reviewPosition
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.inkFaint)
            Text(ReviewBar.status(count: count, position: position))
                .monospacedDigit()
                .fixedSize()
            HStack(spacing: 2) {
                Button { store.stepReview(by: -1) } label: { Image(systemName: "chevron.up") }
                    .help("Previous AI Version (⌥⌘←)")
                    .accessibilityLabel("Previous AI version")
                Button { store.stepReview(by: 1) } label: { Image(systemName: "chevron.down") }
                    .help("Next AI Version (⌥⌘→)")
                    .accessibilityLabel("Next AI version")
            }
            .buttonStyle(.borderless)
            Spacer(minLength: 12)
            Group {
                Button("Reject") { store.rejectAIVersion() }
                    .help("Remove the AI version and go back to the text below it (⌥⌘⌫)")
                Button("Keep") { store.keepAIVersion() }
                    .help("Keep the AI version (⌥⌘K)")
            }
            .controlSize(.small)
            .disabled(position == nil)
            Button("Keep All") { store.keepAllAIVersions() }
                .controlSize(.small)
                .help("Keep all AI versions that are left")
            Button("Done") { store.closeReview() }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.inkSecondary)
                .help("Close; what is left stays marked AI")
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
    }

    static func status(count: Int, position: Int?) -> String {
        if let position { return "\(position) of \(count) to check" }
        return count == 1 ? "1 AI version to check" : "\(count) AI versions to check"
    }
}
