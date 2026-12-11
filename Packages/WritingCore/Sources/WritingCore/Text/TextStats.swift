import Foundation

/// Counting on plain text with light Markdown (SPEC §5.11). Markers are excluded.
public enum TextStats {
    /// Words via the system's Unicode-aware word segmentation (Czech and English).
    public static func wordCount(_ text: String) -> Int {
        let plain = MarkdownScanner.stripMarkers(text)
        var count = 0
        plain.enumerateSubstrings(in: plain.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }
}
