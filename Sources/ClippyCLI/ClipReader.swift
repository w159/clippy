import ClippyCLICore
import CryptoKit
import Foundation

/// One clip row as the CLI needs it. Content of sensitive clips is never loaded into output.
struct CLIClip {
    var id: Int64
    var text: String
    var kind: String
    var createdAt: Date
    var sourceApp: String?
    var title: String?
    var mediaFilename: String?
    var filePath: String?
    var byteSize: Int?

    /// Mirrors Swift `Clip.contentKey` / MCP `contentKey`.
    var contentKey: String {
        func digest(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        if kind == "image" || kind == "file" {
            if let mediaFilename { return "m-" + mediaFilename }
            return "p-" + digest(filePath ?? text)
        }
        return "t-" + digest(text)
    }
}

/// Read-only access to the clip history with sensitive clips filtered out. A plain database
/// is read directly; an encrypted one is read through the running app (`HistoryBridge`).
struct ClipReader {
    private let source: SQLRowSource
    let flags: SensitiveFlags

    /// Default location of the app database.
    static var defaultSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clippy", isDirectory: true)
    }

    /// Opens `databasePath` read-only. The sidecar lives beside the database file.
    init(databasePath: String?) throws {
        let path = databasePath ?? Self.defaultSupportDirectory.appendingPathComponent("clippy.sqlite").path
        guard FileManager.default.fileExists(atPath: path) else { throw CLIError.runtime("database not found: \(path)") }
        let support = URL(fileURLWithPath: path).deletingLastPathComponent()
        guard HistoryFormat.isEncryptedDatabase(atPath: path) else {
            source = try PlainHistory(path: path)
            flags = SensitiveFlags.load(supportDirectory: support)
            return
        }
        do {
            let bridge = try HistoryBridgeClient(supportDirectory: support)
            flags = try bridge.sensitiveFlags()
            source = bridge
        } catch HistoryBridgeError.unavailable {
            throw CLIError.runtime("""
                the clip history is encrypted. Open Clippy, and check that Settings > Privacy & Security lets \
                the command line tool and MCP server read it
                """)
        }
    }

    private static let columns = "id, contentText, contentKind, createdAt, sourceAppName, userTitle, mediaFilename, filePath, byteSize"

    private static func clip(_ row: SQLRow) -> CLIClip {
        CLIClip(id: row["id"]?.int64 ?? 0, text: row["contentText"]?.string ?? "",
                kind: row["contentKind"]?.string ?? "text",
                createdAt: row["createdAt"]?.string.flatMap(HistoryFormat.date(from:)) ?? .distantPast,
                sourceApp: row["sourceAppName"]?.string, title: row["userTitle"]?.string,
                mediaFilename: row["mediaFilename"]?.string, filePath: row["filePath"]?.string,
                byteSize: row["byteSize"]?.int64.map(Int.init))
    }

    /// Pages through `sql` until `limit` clips the caller may see are collected.
    private func visibleClips(_ sql: String, _ arguments: [SQLValue], limit: Int) throws -> [CLIClip] {
        var results: [CLIClip] = []
        var offset: Int64 = 0
        while results.count < limit {
            let page = try source.rows("\(sql) LIMIT 100 OFFSET ?", arguments + [.integer(offset)]).map(Self.clip)
            if page.isEmpty { break }
            offset += Int64(page.count)
            results += page.filter { !flags.isSensitive(contentKey: $0.contentKey) }
        }
        return Array(results.prefix(limit))
    }

    /// Newest-first listing; sensitive clips are skipped.
    func list(limit: Int, kind: String?) throws -> [CLIClip] {
        let filter = kind == nil ? "" : "WHERE contentKind = ?"
        return try visibleClips("SELECT \(Self.columns) FROM clips \(filter) ORDER BY createdAt DESC, id DESC",
                                kind.map { [.text($0)] } ?? [], limit: limit)
    }

    /// FTS5 search over clip text and titles; words are ANDed, quoted phrases kept.
    func search(_ query: String, limit: Int) throws -> [CLIClip] {
        let match = Self.ftsQuery(query)
        guard !match.isEmpty else { return [] }
        let columns = Self.columns.split(separator: ",")
            .map { "clips." + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        return try visibleClips("""
            SELECT \(columns) FROM clips JOIN clips_fts ON clips_fts.rowid = clips.id
            WHERE clips_fts MATCH ? ORDER BY rank
            """, [.text(match)], limit: limit)
    }

    /// Fetches one clip, or nil when missing. Caller decides how to treat sensitivity.
    func clip(id: Int64) throws -> CLIClip? {
        try source.rows("SELECT \(Self.columns) FROM clips WHERE id = ?", [.integer(id)]).first.map(Self.clip)
    }

    /// Counts by kind plus how many are withheld as sensitive.
    func stats() throws -> (total: Int, byKind: [String: Int], sensitive: Int) {
        var total = 0
        var sensitive = 0
        var byKind: [String: Int] = [:]
        var lastID: Int64 = 0
        // In pages by id, so a large history never sits in memory whole.
        while true {
            let page = try source.rows(
                "SELECT \(Self.columns) FROM clips WHERE id > ? ORDER BY id LIMIT 500", [.integer(lastID)]).map(Self.clip)
            guard let last = page.last else { return (total, byKind, sensitive) }
            lastID = last.id
            for clip in page {
                total += 1
                byKind[clip.kind, default: 0] += 1
                if flags.isSensitive(contentKey: clip.contentKey) { sensitive += 1 }
            }
        }
    }

    /// Quotes every term so FTS operators in user input cannot change the query.
    static func ftsQuery(_ raw: String) -> String {
        var terms: [String] = []
        var current = ""
        var inQuote = false
        for char in raw {
            if char == "\"" {
                if inQuote, !current.isEmpty { terms.append(current) }
                current = ""
                inQuote.toggle()
            } else if char.isWhitespace && !inQuote {
                if !current.isEmpty { terms.append(current) }
                current = ""
            } else { current.append(char) }
        }
        if !current.isEmpty { terms.append(current) }
        return terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " ")
    }
}
