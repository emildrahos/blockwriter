import Foundation
import Testing
@testable import WritingCore

@Suite("Light Markdown scanner")
struct MarkdownScannerTests {
    /// Renders spans as a compact description, e.g. "b:2-6" (kind:content range).
    func describe(_ text: String) -> [String] {
        MarkdownScanner.spans(in: text)
            .sorted { $0.openMarker.location < $1.openMarker.location }
            .map { "\($0.kind == .bold ? "b" : "i"):\($0.content.location)-\(NSMaxRange($0.content))" }
    }

    @Test func italicWithAsterisk() {
        #expect(describe("a *b* c") == ["i:3-4"])
        #expect(MarkdownScanner.markerRanges(in: "a *b* c") == [NSRange(location: 2, length: 1), NSRange(location: 4, length: 1)])
    }

    @Test func italicWithUnderscore() {
        #expect(describe("_word_") == ["i:1-5"])
    }

    @Test func bold() {
        #expect(describe("**bold** text") == ["b:2-6"])
        #expect(describe("__bold__") == ["b:2-6"])
    }

    @Test func boldItalic() {
        let spans = MarkdownScanner.spans(in: "***both***")
        #expect(spans.count == 2)
        #expect(Set(spans.map(\.kind)) == [.bold, .italic])
        #expect(MarkdownScanner.stripMarkers("***both***") == "both")
    }

    @Test func nestedItalicInBold() {
        #expect(MarkdownScanner.stripMarkers("**bold *and italic* here**") == "bold and italic here")
    }

    @Test func intrawordUnderscoreIsNotEmphasis() {
        #expect(describe("snake_case_name") == [])
        #expect(MarkdownScanner.stripMarkers("snake_case_name") == "snake_case_name")
    }

    @Test func intrawordAsteriskIsEmphasis() {
        #expect(describe("un*frigging*believable") == ["i:3-11"])
    }

    @Test func unmatchedMarkersStayText() {
        #expect(describe("2 * 3 = 6") == [])
        #expect(describe("*open only") == [])
        #expect(describe("closing only*") == [])
        #expect(MarkdownScanner.stripMarkers("**not closed") == "**not closed")
    }

    @Test func spacesInsideMarkersPreventEmphasis() {
        #expect(describe("* not italic *") == [])
    }

    @Test func emphasisDoesNotCrossLines() {
        #expect(describe("*one\ntwo*") == [])
        #expect(describe("*one*\n*two*") == ["i:1-4", "i:7-10"])
    }

    @Test func czechTextAndUTF16Offsets() {
        let text = "Příliš *žluťoučký* kůň"
        let spans = MarkdownScanner.spans(in: text)
        #expect(spans.count == 1)
        let content = (text as NSString).substring(with: spans[0].content)
        #expect(content == "žluťoučký")
        #expect(MarkdownScanner.stripMarkers(text) == "Příliš žluťoučký kůň")
    }

    @Test func emojiBeforeMarkersKeepsOffsetsCorrect() {
        let text = "👋🏽 **hi**"
        let span = try! #require(MarkdownScanner.spans(in: text).first)
        #expect((text as NSString).substring(with: span.content) == "hi")
    }

    @Test func punctuationAroundMarkers() {
        #expect(describe("(*quoted*)") == ["i:2-8"])
        #expect(describe("„*citace*“") == ["i:2-8"])
    }

    @Test func multipleSpansOnOneLine() {
        #expect(describe("*a* and **b** and _c_") == ["i:1-2", "b:10-11", "i:19-20"])
    }
}
