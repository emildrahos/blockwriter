import Foundation

/// ⌘B / ⌘I (SPEC §5.12): wrap or unwrap a selection with Markdown markers.
/// Ranges are UTF-16 (`NSRange`), like the text views.
public enum Emphasis: Sendable {
    case bold, italic

    var marker: String { self == .bold ? "**" : "*" }
}

public struct EmphasisEdit: Equatable, Sendable {
    public var text: String
    public var selection: NSRange
}

extension Emphasis {
    /// Toggles emphasis on `selection` in `text`.
    ///
    /// - Empty selection: inserts an empty pair with the cursor inside it, or removes an
    ///   empty pair the cursor sits in.
    /// - Surrounding whitespace is left outside the markers.
    /// - Already emphasised (markers just outside or just inside the selection): unwrapped.
    ///   `*` runs are read by length so bold and italic combine: `***x***` is both.
    /// - Several lines: each non-empty line is wrapped separately (emphasis never crosses
    ///   a line break).
    public func toggle(in text: String, selection: NSRange) -> EmphasisEdit {
        let ns = text as NSString
        let sel = NSRange(location: min(selection.location, ns.length),
                          length: min(selection.length, ns.length - min(selection.location, ns.length)))
        let m = marker as NSString

        if sel.length == 0, let word = wordRange(in: ns, around: sel.location) {
            // Caret inside a word: toggle the whole word, keep the caret where it was.
            let edit = toggle(in: text, selection: word)
            let delta = ((edit.text as NSString).length - ns.length) / 2
            return EmphasisEdit(text: edit.text, selection: NSRange(location: sel.location + delta, length: 0))
        }
        if sel.length == 0 {
            let loc = sel.location
            if loc >= m.length, loc + m.length <= ns.length,
               ns.substring(with: NSRange(location: loc - m.length, length: m.length)) == marker,
               ns.substring(with: NSRange(location: loc, length: m.length)) == marker,
               isPresent(before: run(ns, endingAt: loc - 0), after: run(ns, startingAt: loc)) {
                let out = ns.replacingCharacters(in: NSRange(location: loc - m.length, length: 2 * m.length), with: "")
                return EmphasisEdit(text: out, selection: NSRange(location: loc - m.length, length: 0))
            }
            let out = ns.replacingCharacters(in: sel, with: marker + marker)
            return EmphasisEdit(text: out, selection: NSRange(location: loc + m.length, length: 0))
        }

        // Trim whitespace off both ends of the selection.
        var range = sel
        let ws = CharacterSet.whitespacesAndNewlines
        while range.length > 0, isIn(ws, ns.character(at: range.location)) { range.location += 1; range.length -= 1 }
        while range.length > 0, isIn(ws, ns.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }
        guard range.length > 0 else { return EmphasisEdit(text: text, selection: sel) }

        let inner = ns.substring(with: range)
        if inner.contains("\n") { return wrapLines(ns, range) }

        // Markers just outside the selection: remove them.
        let before = run(ns, endingAt: range.location), after = run(ns, startingAt: NSMaxRange(range))
        if let k = removable(before: before, after: after) {
            var out = ns.replacingCharacters(in: NSRange(location: NSMaxRange(range), length: k), with: "") as NSString
            out = out.replacingCharacters(in: NSRange(location: range.location - k, length: k), with: "") as NSString
            return EmphasisEdit(text: out as String, selection: NSRange(location: range.location - k, length: range.length))
        }
        // Markers just inside the selection: remove them.
        let innerNS = inner as NSString
        let lead = run(innerNS, startingAt: 0), trail = run(innerNS, endingAt: innerNS.length)
        if innerNS.length > lead.count + trail.count || (lead.char != trail.char),
           let k = removable(before: trail.char == lead.char ? lead : (0, lead.char), after: trail),
           innerNS.length > 2 * k {
            let stripped = innerNS.substring(with: NSRange(location: k, length: innerNS.length - 2 * k))
            let out = ns.replacingCharacters(in: range, with: stripped)
            return EmphasisEdit(text: out, selection: NSRange(location: range.location, length: (stripped as NSString).length))
        }

        let out = ns.replacingCharacters(in: range, with: marker + inner + marker)
        return EmphasisEdit(text: out, selection: NSRange(location: range.location + m.length, length: range.length))
    }

    /// The word around a caret strictly inside it (word characters on both sides).
    private func wordRange(in ns: NSString, around loc: Int) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < ns.length, let scalar = Unicode.Scalar(ns.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "’"
        }
        guard isWord(loc - 1), isWord(loc) else { return nil }
        var start = loc, end = loc
        while isWord(start - 1) { start -= 1 }
        while isWord(end) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    private func wrapLines(_ ns: NSString, _ range: NSRange) -> EmphasisEdit {
        let lines = ns.substring(with: range).components(separatedBy: "\n")
        let wrapped = lines.map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let r = line.range(of: trimmed) else { return line }
            return line.replacingCharacters(in: r, with: marker + trimmed + marker)
        }.joined(separator: "\n")
        let out = ns.replacingCharacters(in: range, with: wrapped)
        return EmphasisEdit(text: out, selection: NSRange(location: range.location, length: (wrapped as NSString).length))
    }

    /// How many marker characters to remove on each side, if this emphasis is present.
    private func removable(before: (count: Int, char: unichar?), after: (count: Int, char: unichar?)) -> Int? {
        guard before.char == after.char, let c = before.char else { return nil }
        let n = min(before.count, after.count)
        switch self {
        case .bold: return c == Self.star && n >= 2 ? 2 : nil
        case .italic: return (c == Self.underscore && n >= 1) || (c == Self.star && n % 2 == 1) ? 1 : nil
        }
    }

    private func isPresent(before: (count: Int, char: unichar?), after: (count: Int, char: unichar?)) -> Bool {
        removable(before: before, after: after) != nil
    }

    private static let star = unichar(UInt8(ascii: "*"))
    private static let underscore = unichar(UInt8(ascii: "_"))

    /// The run of `*` or `_` ending at `end` (exclusive).
    private func run(_ ns: NSString, endingAt end: Int) -> (count: Int, char: unichar?) {
        guard end > 0 else { return (0, nil) }
        let c = ns.character(at: end - 1)
        guard c == Self.star || c == Self.underscore else { return (0, nil) }
        var i = end - 1, n = 0
        while i >= 0, ns.character(at: i) == c { n += 1; i -= 1 }
        return (n, c)
    }

    /// The run of `*` or `_` starting at `start`.
    private func run(_ ns: NSString, startingAt start: Int) -> (count: Int, char: unichar?) {
        guard start < ns.length else { return (0, nil) }
        let c = ns.character(at: start)
        guard c == Self.star || c == Self.underscore else { return (0, nil) }
        var i = start, n = 0
        while i < ns.length, ns.character(at: i) == c { n += 1; i += 1 }
        return (n, c)
    }

    private func isIn(_ set: CharacterSet, _ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return false }
        return set.contains(scalar)
    }
}
