import Foundation

/// One emphasis span found in text. Ranges are UTF-16 based (`NSRange`) so
/// the editor can apply them to `NSTextStorage` directly.
public struct EmphasisSpan: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case italic, bold }

    public var kind: Kind
    public var openMarker: NSRange
    public var closeMarker: NSRange

    /// Text between the markers.
    public var content: NSRange {
        NSRange(location: NSMaxRange(openMarker), length: closeMarker.location - NSMaxRange(openMarker))
    }

    public init(kind: Kind, openMarker: NSRange, closeMarker: NSRange) {
        self.kind = kind
        self.openMarker = openMarker
        self.closeMarker = closeMarker
    }
}

/// Light Markdown: `**bold**`, `*italic*`, `_italic_`, `***both***`.
/// Simplified CommonMark emphasis rules (flanking delimiter runs, the
/// "rule of 3", no intraword `_`). Emphasis never crosses a line break.
/// Unmatched markers are ordinary text. See SPEC §5.12 and §11.
public enum MarkdownScanner {
    public static func spans(in text: String) -> [EmphasisSpan] {
        var result: [EmphasisSpan] = []
        // Scalars with their UTF-16 offsets, split into lines.
        var line: [(scalar: Unicode.Scalar, offset: Int)] = []
        var offset = 0
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" {
                scanLine(line, into: &result)
                line.removeAll(keepingCapacity: true)
            } else {
                line.append((scalar, offset))
            }
            offset += scalar.utf16.count
        }
        scanLine(line, into: &result)
        return result
    }

    /// Ranges of all marker characters, sorted and non-overlapping.
    public static func markerRanges(in text: String) -> [NSRange] {
        spans(in: text)
            .flatMap { [$0.openMarker, $0.closeMarker] }
            .sorted { $0.location < $1.location }
    }

    /// The text with all emphasis markers removed (for stats and plain-text export).
    public static func stripMarkers(_ text: String) -> String {
        let ranges = markerRanges(in: text)
        guard !ranges.isEmpty else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for r in ranges {
            if r.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: r.location - cursor))
            }
            cursor = max(cursor, NSMaxRange(r))
        }
        if cursor < ns.length {
            out += ns.substring(from: cursor)
        }
        return out
    }

    // MARK: - Delimiter algorithm

    private struct Delimiter {
        var char: Unicode.Scalar
        /// UTF-16 offset of the first remaining marker char in the run.
        var start: Int
        var count: Int
        let originalCount: Int
        let canOpen: Bool
        let canClose: Bool
    }

    private static func scanLine(_ line: [(scalar: Unicode.Scalar, offset: Int)], into result: inout [EmphasisSpan]) {
        guard line.contains(where: { $0.scalar == "*" || $0.scalar == "_" }) else { return }

        var delimiters: [Delimiter] = []
        var i = 0
        while i < line.count {
            let c = line[i].scalar
            guard c == "*" || c == "_" else { i += 1; continue }
            var j = i
            while j < line.count && line[j].scalar == c { j += 1 }
            let before: Unicode.Scalar? = i > 0 ? line[i - 1].scalar : nil
            let after: Unicode.Scalar? = j < line.count ? line[j].scalar : nil
            let (open, close) = flanking(char: c, before: before, after: after)
            if open || close {
                delimiters.append(Delimiter(char: c, start: line[i].offset, count: j - i,
                                            originalCount: j - i, canOpen: open, canClose: close))
            }
            i = j
        }

        var closerIndex = 0
        while closerIndex < delimiters.count {
            let closer = delimiters[closerIndex]
            guard closer.canClose, closer.count > 0 else { closerIndex += 1; continue }

            var openerIndex: Int? = nil
            var k = closerIndex - 1
            while k >= 0 {
                let o = delimiters[k]
                if o.char == closer.char, o.canOpen, o.count > 0 {
                    let oddMatch = (o.canClose || closer.canOpen)
                        && (o.originalCount + closer.originalCount) % 3 == 0
                        && !(o.originalCount % 3 == 0 && closer.originalCount % 3 == 0)
                    if !oddMatch { openerIndex = k; break }
                }
                k -= 1
            }

            guard let oi = openerIndex else { closerIndex += 1; continue }

            let use = (delimiters[oi].count >= 2 && closer.count >= 2) ? 2 : 1
            let openRange = NSRange(location: delimiters[oi].start + delimiters[oi].count - use, length: use)
            let closeRange = NSRange(location: closer.start, length: use)
            result.append(EmphasisSpan(kind: use == 2 ? .bold : .italic, openMarker: openRange, closeMarker: closeRange))

            // Delimiters between opener and closer can no longer match.
            for m in (oi + 1)..<closerIndex { delimiters[m].count = 0 }
            delimiters[oi].count -= use
            delimiters[closerIndex].start += use
            delimiters[closerIndex].count -= use
            if delimiters[closerIndex].count == 0 { closerIndex += 1 }
        }
    }

    private static func flanking(char: Unicode.Scalar, before: Unicode.Scalar?, after: Unicode.Scalar?) -> (open: Bool, close: Bool) {
        let beforeSpace = before.map(isWhitespace) ?? true
        let afterSpace = after.map(isWhitespace) ?? true
        let beforePunct = before.map(isPunctuation) ?? false
        let afterPunct = after.map(isPunctuation) ?? false

        let left = !afterSpace && (!afterPunct || beforeSpace || beforePunct)
        let right = !beforeSpace && (!beforePunct || afterSpace || afterPunct)

        if char == "_" {
            return (left && (!right || beforePunct), right && (!left || afterPunct))
        }
        return (left, right)
    }

    private static func isWhitespace(_ s: Unicode.Scalar) -> Bool {
        s.properties.isWhitespace
    }

    private static func isPunctuation(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            true
        default:
            false
        }
    }
}
