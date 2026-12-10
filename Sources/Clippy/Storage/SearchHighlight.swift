import Foundation

/// Where in a clip a search hit matched. `.ocr` marks clips found only through
/// their recognised image text so the UI can say so.
enum SearchMatchLocation: String, Equatable {
    case text, title, ocr
}

/// Pure helpers for marking search matches in result text.
enum SearchHighlight {
    /// Ranges of `text` that match the positive free-text words and phrases of
    /// `query`, case- and diacritic-insensitive, sorted and merged so they never
    /// overlap. Operators, negations and filters are ignored. Ranges are valid
    /// indices into `text` (Unicode-safe: composed and decomposed forms match).
    static func ranges(in text: String, for query: String, limit: Int = 200) -> [Range<String.Index>] {
        ranges(in: text, for: parsed(query), limit: limit)
    }

    /// `ClipQueryParser.parse` memoized by query string: every visible row asks for the same parse
    /// on each pass, so it must not be redone per row. Only the highlight terms are read from it,
    /// so the `now`-relative date fields going stale in the memo is harmless.
    static func parsed(_ query: String) -> ParsedQuery {
        let key = query as NSString
        if let hit = parseMemo.object(forKey: key) { return hit.value }
        let result = ClipQueryParser.parse(query)
        parseMemo.setObject(ParsedBox(result), forKey: key)
        return result
    }

    private final class ParsedBox {
        let value: ParsedQuery
        init(_ value: ParsedQuery) { self.value = value }
    }

    /// NSCache is thread-safe, so the wrapper is Sendable.
    private final class ParseMemo: @unchecked Sendable {
        private let storage: NSCache<NSString, ParsedBox> = {
            let cache = NSCache<NSString, ParsedBox>()
            cache.countLimit = 32
            return cache
        }()

        func object(forKey key: NSString) -> ParsedBox? { storage.object(forKey: key) }
        func setObject(_ value: ParsedBox, forKey key: NSString) { storage.setObject(value, forKey: key) }
    }

    private static let parseMemo = ParseMemo()

    /// Same as `ranges(in:for:)` for an already parsed query.
    static func ranges(in text: String, for parsed: ParsedQuery, limit: Int = 200) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for needle in parsed.highlightTerms + parsed.hashTerms.map({ "#" + $0 }) where !needle.isEmpty {
            let wordStartsOnly = matchesWordStartsOnly(needle)
            var searchStart = text.startIndex
            while searchStart < text.endIndex, found.count < limit * 4,
                let hit = text.range(
                    of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchStart..<text.endIndex)
            {
                if !wordStartsOnly || isWordStart(hit.lowerBound, in: text) { found.append(hit) }
                searchStart = hit.upperBound > hit.lowerBound ? hit.upperBound : text.index(after: hit.lowerBound)
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for range in found {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<Swift.max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return Array(merged.prefix(limit))
    }

    /// One or two plain ASCII letters or digits match the start of a word, never the inside of one.
    /// Other scripts keep fragment matching: the word index does not split, say, Chinese text into words.
    static func matchesWordStartsOnly(_ needle: String) -> Bool {
        needle.count <= 2 && !needle.isEmpty && needle.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func isWordStart(_ index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        let before = text[text.index(before: index)]
        return !(before.isLetter || before.isNumber)
    }

    /// Case- and diacritic-insensitive match, with the search's rule for very short needles.
    static func contains(_ haystack: String, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        var start = haystack.startIndex
        while let hit = haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                                       range: start..<haystack.endIndex) {
            if !matchesWordStartsOnly(needle) || isWordStart(hit.lowerBound, in: haystack) { return true }
            start = haystack.index(after: hit.lowerBound)
        }
        return false
    }

    /// One line of `text` around its first match, so a hit deep in a long clip shows why it was found.
    /// Nil when the match is already within the first `visible` characters, or there is none.
    static func snippet(of text: String, for parsed: ParsedQuery, visible: Int = 60) -> String? {
        let body = String(text.prefix(100_000))
        guard let hit = ranges(in: body, for: parsed, limit: 1).first,
              body.distance(from: body.startIndex, to: hit.lowerBound) >= visible else { return nil }
        let from = body.index(hit.lowerBound, offsetBy: -24, limitedBy: body.startIndex) ?? body.startIndex
        let to = body.index(hit.upperBound, offsetBy: 240, limitedBy: body.endIndex) ?? body.endIndex
        let line = body[from..<to].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return from == body.startIndex ? line : "\u{2026}" + line
    }
}
