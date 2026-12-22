import Foundation

/// The words that differ between two texts, as UTF-16 ranges in each.
public struct TextDiff: Sendable, Equatable {
    public var old: [NSRange]
    public var new: [NSRange]

    static let none = TextDiff(old: [], new: [])
    /// Texts with a longer differing part are not compared: it would get slow.
    static let limit = 1500

    /// Whole words and single punctuation marks are compared. When most of the text differs
    /// (a translation, a rewrite) nothing is marked: marking everything tells nothing.
    public static func words(from old: String, to new: String) -> TextDiff {
        guard old != new else { return none }
        let result = compare(Token.split(old, spaces: false), Token.split(new, spaces: false), old, new)
        if let result { return result }
        // The same words: only the spacing differs.
        return compare(Token.split(old, spaces: true), Token.split(new, spaces: true), old, new) ?? none
    }

    private struct Token {
        var text: Substring
        var range: NSRange

        static func split(_ text: String, spaces: Bool) -> [Token] {
            var tokens: [Token] = []
            var offset = 0
            var index = text.startIndex
            func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
            while index < text.endIndex {
                let first = text[index]
                var end = text.index(after: index)
                if isWord(first) {
                    while end < text.endIndex, isWord(text[end]) { end = text.index(after: end) }
                }
                let part = text[index..<end]
                let length = part.utf16.count
                if spaces || !first.isWhitespace { tokens.append(Token(text: part, range: NSRange(location: offset, length: length))) }
                offset += length
                index = end
            }
            return tokens
        }
    }

    /// `nil` if all tokens are the same.
    private static func compare(_ a: [Token], _ b: [Token], _ old: String, _ new: String) -> TextDiff? {
        func plain(_ text: Substring) -> String { text.folding(options: .diacriticInsensitive, locale: nil) }

        // Only accents changed: word by word, whatever the length and however many.
        if a.count == b.count, zip(a, b).allSatisfy({ $0.text == $1.text || plain($0.text) == plain($1.text) }) {
            let changed = a.indices.filter { a[$0].text != b[$0].text }
            return changed.isEmpty ? nil : TextDiff(old: joined(changed.map { a[$0].range }, in: old),
                                                    new: joined(changed.map { b[$0].range }, in: new))
        }

        // The same beginning and end need no comparing.
        var start = 0
        while start < min(a.count, b.count), a[start].text == b[start].text { start += 1 }
        var tail = 0
        while tail < min(a.count, b.count) - start, a[a.count - 1 - tail].text == b[b.count - 1 - tail].text { tail += 1 }
        let restA = a[start..<(a.count - tail)], restB = b[start..<(b.count - tail)]
        guard restA.count <= limit, restB.count <= limit else { return none }

        // Numbers instead of words: faster to compare.
        var numbers: [Substring: Int] = [:]
        func number(_ token: Token) -> Int {
            if let known = numbers[token.text] { return known }
            numbers[token.text] = numbers.count
            return numbers.count - 1
        }
        let x = restA.map(number), y = restB.map(number)

        // Few words in common: a different text. Checked first, as this is also the slow case.
        let total = max(a.count, b.count)
        var counts: [Int: Int] = [:]
        for n in x { counts[n, default: 0] += 1 }
        var common = start + tail
        for n in y where counts[n, default: 0] > 0 { counts[n]! -= 1; common += 1 }
        if total >= 8, Double(common) < 0.4 * Double(total) { return none }

        var goneA: [Int] = [], newB: [Int] = []
        for change in y.difference(from: x) {
            switch change {
            case .remove(let i, _, _): goneA.append(start + i)
            case .insert(let i, _, _): newB.append(start + i)
            }
        }
        guard !goneA.isEmpty || !newB.isEmpty else { return nil }
        if total >= 8, Double(max(goneA.count, newB.count)) > 0.6 * Double(total) { return none }
        return TextDiff(old: joined(goneA.sorted().map { a[$0].range }, in: old), new: joined(newB.sorted().map { b[$0].range }, in: new))
    }

    /// Neighbouring ranges with only spaces between them become one.
    private static func joined(_ ranges: [NSRange], in text: String) -> [NSRange] {
        let ns = text as NSString
        var result: [NSRange] = []
        for range in ranges {
            if let last = result.last {
                let gap = NSRange(location: NSMaxRange(last), length: range.location - NSMaxRange(last))
                if gap.length == 0 || (gap.length <= 3 && ns.substring(with: gap).allSatisfy { $0 == " " }) {
                    result[result.count - 1].length = NSMaxRange(range) - last.location
                    continue
                }
            }
            result.append(range)
        }
        return result
    }
}
