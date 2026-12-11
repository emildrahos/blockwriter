import Foundation

/// Editing rules for text whose emphasis markers are hidden (rendered-only Markdown,
/// SPEC §11). The text keeps its `**` / `*` markers; these rules keep the cursor off
/// invisible positions and keep marker pairs balanced through edits. UTF-16 offsets.
public struct HiddenMarkers {
    public let text: String
    public let spans: [EmphasisSpan]
    /// Every marker range with whether it opens its span.
    private let markers: [(range: NSRange, opens: Bool)]
    private let ns: NSString

    public init(text: String) {
        self.text = text
        self.ns = text as NSString
        self.spans = MarkdownScanner.spans(in: text)
        self.markers = spans.flatMap { [($0.openMarker, true), ($0.closeMarker, false)] }
            .sorted { $0.0.location < $1.0.location }
    }

    public var isEmpty: Bool { spans.isEmpty }

    /// Is the character at `index` part of a marker?
    public func isHidden(_ index: Int) -> Bool {
        markers.contains { NSLocationInRange(index, $0.range) }
    }

    /// The marker a caret position falls strictly inside.
    private func marker(strictlyContaining position: Int) -> (range: NSRange, opens: Bool)? {
        markers.first { $0.range.location < position && position < NSMaxRange($0.range) }
    }

    /// True if only hidden characters lie between two caret positions.
    public func looksTheSame(_ a: Int, _ b: Int) -> Bool {
        let lo = min(a, b), hi = max(a, b)
        return (lo..<hi).allSatisfy(isHidden)
    }

    /// Moves from `position` over hidden characters directly next to it.
    public func skipHidden(from position: Int, forward: Bool) -> Int {
        var p = position
        if forward { while p < ns.length, isHidden(p) { p += 1 } } else { while p > 0, isHidden(p - 1) { p -= 1 } }
        return p
    }

    /// Where the caret should really go when it is asked to move from `old` to `new`.
    /// Keyboard moves keep their direction and always pass at least one visible character;
    /// clicks inside a marker land just outside the span.
    public func snapCaret(from old: Int, to new: Int, keyboard: Bool) -> Int {
        var p = new
        if let m = marker(strictlyContaining: p) {
            if keyboard && new != old {
                p = new > old ? NSMaxRange(m.range) : m.range.location
            } else {
                p = m.opens ? m.range.location : NSMaxRange(m.range)
            }
        }
        guard keyboard, p != old, looksTheSame(old, p) else { return p }
        // The move only crossed hidden characters: take one more visible step.
        if p > old {
            p = skipHidden(from: p, forward: true)
            guard p < ns.length else { return p }
            p = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: p))
            if let m = marker(strictlyContaining: p) { p = NSMaxRange(m.range) }
        } else {
            p = skipHidden(from: p, forward: false)
            guard p > 0 else { return p }
            p = ns.rangeOfComposedCharacterSequence(at: p - 1).location
            if let m = marker(strictlyContaining: p) { p = m.range.location }
        }
        return p
    }

    /// A non-empty selection never starts or ends inside a marker.
    public func snapSelection(_ range: NSRange) -> NSRange {
        var start = range.location, end = NSMaxRange(range)
        if let m = marker(strictlyContaining: start) { start = m.range.location }
        if let m = marker(strictlyContaining: end) { end = NSMaxRange(m.range) }
        return NSRange(location: start, length: end - start)
    }

    /// An edit rewritten to keep markers balanced, or `nil` if it needs no change.
    public struct Edit: Equatable, Sendable {
        public var range: NSRange
        public var replacement: String
        /// Caret after the edit.
        public var caret: Int
    }

    /// Rewrites replacing `range` with `replacement` so that markers stay paired:
    /// a span whose whole content is deleted loses its markers too (no stray `****`);
    /// otherwise markers inside the range are kept, and only visible text is replaced.
    public func balancedEdit(replacing range: NSRange, with replacement: String) -> Edit? {
        // A line break inside emphasis closes it before the break and reopens it after
        // (emphasis never crosses a line break, so the markers would otherwise show).
        if replacement.contains(where: \.isNewline) {
            let enclosing = spans
                .filter { $0.content.location < range.location && NSMaxRange(range) < NSMaxRange($0.content) }
                .sorted { $0.openMarker.location < $1.openMarker.location }
            if !enclosing.isEmpty {
                let closes = enclosing.reversed().map { ns.substring(with: $0.closeMarker) }.joined()
                let opens = enclosing.map { ns.substring(with: $0.openMarker) }.joined()
                let text = closes + replacement + opens
                return Edit(range: range, replacement: text, caret: range.location + (text as NSString).length)
            }
        }
        guard range.length > 0 else { return nil }
        var overall = range
        // A deletion that takes a span's whole content takes its markers too.
        var removed: [NSRange] = []
        if replacement.isEmpty {
            for span in spans where span.content.length > 0
                && span.content.location >= range.location && NSMaxRange(span.content) <= NSMaxRange(range) {
                removed += [span.openMarker, span.closeMarker]
                overall = NSUnionRange(overall, NSUnionRange(span.openMarker, span.closeMarker))
            }
        }
        // Other markers touched by the edit are kept whole.
        var kept: [NSRange] = []
        for m in markers.map(\.range) where !removed.contains(m) && NSIntersectionRange(m, overall).length > 0 {
            kept.append(m)
            overall = NSUnionRange(overall, m)
        }
        guard overall != range || !kept.isEmpty else { return nil }
        // Visible text in the range is replaced; kept markers stay in order around the
        // replacement, which goes where the original range started.
        let lead = kept.filter { $0.location < range.location }.map { ns.substring(with: $0) }.joined()
        let trail = kept.filter { $0.location >= range.location }.map { ns.substring(with: $0) }.joined()
        let caret = overall.location + (lead as NSString).length + (replacement as NSString).length
        return Edit(range: overall, replacement: lead + replacement + trail, caret: caret)
    }
}
