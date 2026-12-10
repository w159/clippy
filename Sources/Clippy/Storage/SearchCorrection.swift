import Foundation
import GRDB

/// Typo tolerance: when a search finds nothing, the closest words that do occur in the history are tried.
extension ClipDatabase {
    /// `query` with each misspelled plain word replaced by the nearest indexed word, or nil when nothing is
    /// close enough. Words that occur anywhere, short words, filters and quoted phrases are left alone.
    func correctedQuery(for query: String) throws -> String? {
        let words = ClipQueryParser.parse(query).text.split(separator: " ").map(String.init)
            .filter { $0.count >= 4 && $0.allSatisfy(\.isLetter) }
        guard !words.isEmpty else { return nil }
        return try dbQueue.writeWithoutTransaction { db in
            // The index's own word list. Temporary, so it adds nothing to the database file.
            try db.execute(sql: "CREATE VIRTUAL TABLE IF NOT EXISTS temp.clips_vocab USING fts5vocab(main, clips_fts, row)")
            var corrected = query
            for word in words {
                let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                if try Bool.fetchOne(db, sql: "SELECT 1 FROM temp.clips_vocab WHERE instr(term, ?) LIMIT 1",
                                     arguments: [folded]) != nil { continue }
                let allowed = folded.count < 8 ? 1 : 2
                let rows = try Row.fetchCursor(
                    db, sql: "SELECT term, doc FROM temp.clips_vocab WHERE length(term) BETWEEN ? AND ?",
                    arguments: [folded.count - allowed, folded.count + allowed])
                var best: (term: String, distance: Int, clips: Int)?
                while let row = try rows.next() {
                    let term: String = row["term"]
                    let clips: Int = row["doc"]
                    guard term.allSatisfy(\.isLetter) else { continue }
                    let distance = EditDistance.between(folded, term)
                    guard distance <= allowed else { continue }
                    if let best, (best.distance, -best.clips) <= (distance, -clips) { continue }
                    best = (term, distance, clips)
                }
                guard let best, let range = corrected.range(of: word) else { continue }
                corrected.replaceSubrange(range, with: best.term)
            }
            return corrected == query ? nil : corrected
        }
    }
}

enum EditDistance {
    /// Insertions, deletions, substitutions and swaps of neighbours ("invioce") each cost 1.
    static func between(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs), b = Array(rhs)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var beforeLast: [Int] = []
        var last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], beforeLast[j - 2] + 1) }
            }
            (beforeLast, last) = (last, row)
        }
        return last[b.count]
    }
}
