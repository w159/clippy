import Foundation
import GRDB

/// "Forget recent clips": removes what was copied in the last few minutes or hours, for the moment
/// something private was copied by mistake. Pinned and filed clips are kept, as Clear History does.
extension ClipDatabase {
    /// SQL for unfiled clips copied at or after the bound date.
    private static let recentUnfiledSQL = """
        SELECT id FROM clips
        WHERE createdAt >= ? AND id NOT IN (SELECT clipID FROM clip_category)
        """

    /// How many unfiled clips were copied at or after `since`.
    func countUnfiledClips(since: Date) throws -> Int {
        try dbQueue.read { connection in
            try Int.fetchOne(connection, sql: "SELECT COUNT(*) FROM (\(Self.recentUnfiledSQL))",
                             arguments: [since]) ?? 0
        }
    }

    /// Deletes the unfiled clips copied at or after `since` and their now-unused media files.
    /// Returns the deleted ids (for the Spotlight index).
    @discardableResult
    func deleteUnfiledClips(since: Date) throws -> [Int64] {
        let (ids, freed): ([Int64], [String]) = try dbQueue.write { connection in
            let ids = try Int64.fetchAll(connection, sql: Self.recentUnfiledSQL, arguments: [since])
            guard !ids.isEmpty else { return ([], []) }
            let rows = try Row.fetchAll(
                connection,
                sql: "SELECT mediaFilename, thumbFilename FROM clips WHERE id IN (\(Self.recentUnfiledSQL))",
                arguments: [since])
            var names: [String] = []
            for row in rows {
                if let media: String = row["mediaFilename"] { names.append(media) }
                if let thumb: String = row["thumbFilename"] { names.append(thumb) }
            }
            try connection.execute(sql: "DELETE FROM clips WHERE id IN (\(Self.recentUnfiledSQL))", arguments: [since])
            return (ids, try Self.unreferencedFilenames(connection, among: names))
        }
        media.delete(filenames: freed)
        return ids
    }
}
