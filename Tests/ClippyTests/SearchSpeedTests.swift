import GRDB
import XCTest
@testable import Clippy

/// Search cost: the createdAt index migration, the fragment tier being skipped once the
/// whole-word tier fills the page, an unchanged result order, and cheap result publishing.
@MainActor
final class SearchSpeedTests: XCTestCase {
    private func indexNames(_ queue: any DatabaseReader) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(
                db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'clips'")
        }
    }

    private func seed(_ db: ClipDatabase, _ texts: [String]) throws {
        let newest = Date().addingTimeInterval(-10)
        for (index, text) in texts.enumerated() {
            var clip = makeTextClip(text, createdAt: newest.addingTimeInterval(-Double(index) * 10))
            try db.saveCapturedClip(&clip, cap: 10_000)
        }
    }

    // MARK: - Migration

    /// Names of the indexes on clips whose only column is createdAt.
    private func createdAtIndexNames(_ queue: any DatabaseReader) throws -> [String] {
        try queue.read { conn in
            var names: [String] = []
            for name in try String.fetchAll(conn, sql: "SELECT name FROM pragma_index_list('clips')") {
                // Expression/rowid index columns report a NULL name; treat as non-createdAt.
                let columns = try String?.fetchAll(
                    conn, sql: "SELECT name FROM pragma_index_info(?)", arguments: [name])
                if columns == ["createdAt"] { names.append(name) }
            }
            return names.sorted()
        }
    }

    func testMigrationCreatesTheCreatedAtIndex() throws {
        let db = try makeTestDatabase(self)
        XCTAssertEqual(try createdAtIndexNames(db.dbQueue), ["index_clips_on_createdAt"])
        let applied = try db.dbQueue.read { conn in
            try String.fetchAll(conn, sql: "SELECT identifier FROM grdb_migrations")
        }
        XCTAssertTrue(applied.contains(ClipDatabase.searchCreatedAtIndexMigration), "\(applied)")
    }

    func testMigrationDropsADuplicateCreatedAtIndexFromAnEarlierDevBuild() throws {
        let queue = try DatabaseQueue()
        let migrator = ClipDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: "v14-blobs-last")
        try queue.write { conn in
            try conn.execute(sql: "CREATE INDEX IF NOT EXISTS clips_on_createdAt ON clips (createdAt)")
        }
        XCTAssertEqual(try createdAtIndexNames(queue).count, 2)
        try migrator.migrate(queue)
        XCTAssertEqual(try createdAtIndexNames(queue), ["index_clips_on_createdAt"])
    }

    func testMigrationLeavesAnExistingIndexAlone() throws {
        let db = try makeTestDatabase(self)
        let before = try indexNames(db.dbQueue).sorted()
        try ClipDatabase.makeMigrator().migrate(db.dbQueue)
        XCTAssertEqual(try indexNames(db.dbQueue).sorted(), before)
    }

    // MARK: - Tier skip

    func testFullWholeWordTierSkipsTheFragmentScan() throws {
        let db = try makeTestDatabase(self)
        try seed(db, (0..<12).map { "invoice number \($0)" } + ["xinvoicex fragment only"])
        let full = try db.searchTraced(matching: "invoice", limit: 5)
        XCTAssertEqual(full.tiersRead, 2, "titles and whole words only")
        XCTAssertEqual(full.outcome.clips.count, 5)
        // Exactly full is still full: no second read to learn there is nothing more to show.
        let exact = try db.searchTraced(matching: "invoice", limit: 12)
        XCTAssertEqual(exact.tiersRead, 2)
        XCTAssertEqual(exact.outcome.clips.count, 12)
    }

    func testAShortWholeWordTierReadsTheFragmentTierToo() throws {
        let db = try makeTestDatabase(self)
        try seed(db, (0..<12).map { "invoice number \($0)" } + ["xinvoicex fragment only"])
        let traced = try db.searchTraced(matching: "invoice", limit: 50)
        XCTAssertEqual(traced.tiersRead, 4)
        XCTAssertEqual(traced.outcome.clips.count, 13)
        XCTAssertEqual(traced.outcome.clips.last?.contentText, "xinvoicex fragment only")
    }

    // MARK: - Same results and order as the two-tier definition

    /// Whole-word matches (every word starts a word) first, then fragment matches, newest first in each.
    private func expected(_ texts: [String], query: String) -> [String] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        func tokens(_ text: String) -> [String] {
            text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        }
        // `texts` is seeded newest first.
        let matching = texts.filter { text in words.allSatisfy { text.lowercased().contains($0) } }
        let wholeWord = matching.filter { text in
            words.allSatisfy { word in tokens(text).contains { $0.hasPrefix(word) } }
        }
        return wholeWord + matching.filter { !wholeWord.contains($0) }
    }

    func testResultsAndOrderMatchTheTwoTierDefinition() throws {
        let texts = [
            "overbudgeted spend", "budget report q1", "unrelated note", "Budget plan", "the rebudget memo",
            "rebudget reports", "budgets and forecasts", "quarterly report", "budget", "report budget final",
            "BUDGET shouting", "plain words only",
        ]
        let db = try makeTestDatabase(self)
        try seed(db, texts)
        for query in ["budget", "budget report", "rebudget", "report", "forecasts budget", "nomatchatall"] {
            for limit in [3, 50] {
                let got = try db.search(matching: query, limit: limit).clips.map(\.contentText)
                XCTAssertEqual(got, Array(expected(texts, query: query).prefix(limit)), "\(query) limit \(limit)")
            }
        }
    }

    func testSingleWordFragmentTierStillFindsFragmentsAcrossFields() throws {
        let db = try makeTestDatabase(self)
        var titled = makeTextClip("plain body", createdAt: Date().addingTimeInterval(-5))
        titled.userTitle = "megabudgetsheet"
        try db.saveCapturedClip(&titled, cap: 100)
        var whole = makeTextClip("budget words", createdAt: Date().addingTimeInterval(-50))
        try db.saveCapturedClip(&whole, cap: 100)
        let got = try db.search(matching: "budget", limit: 10).clips.map(\.contentText)
        XCTAssertEqual(got, ["budget words", "plain body"])
    }

    // MARK: - Publishing

    private func numbered(_ count: Int, title: String? = nil) -> [Clip] {
        (0..<count).map { index in
            var clip = makeTextClip("clip \(index)", createdAt: Date(timeIntervalSince1970: TimeInterval(index)))
            clip.id = Int64(index + 1)
            clip.userTitle = title
            return clip
        }
    }

    func testPublishingAnIdenticalListAssignsNothing() throws {
        let store = ClipStore(database: try makeTestDatabase(self))
        store.publishResults(numbered(300), matches: [:])
        let version = store.categoryPaneVersion
        store.publishResults(numbered(300), matches: [:])
        XCTAssertEqual(store.categoryPaneVersion, version)
    }

    func testPublishingChangedIdsOrContentAssigns() throws {
        let store = ClipStore(database: try makeTestDatabase(self))
        store.publishResults(numbered(5), matches: [:])
        var version = store.categoryPaneVersion
        store.publishResults(Array(numbered(5).reversed()), matches: [:])
        XCTAssertGreaterThan(store.categoryPaneVersion, version)
        XCTAssertEqual(store.clips.map(\.id), [5, 4, 3, 2, 1])
        version = store.categoryPaneVersion
        store.publishResults(numbered(4), matches: [:])
        XCTAssertGreaterThan(store.categoryPaneVersion, version)
        version = store.categoryPaneVersion
        store.publishResults(numbered(4, title: "renamed"), matches: [:])
        XCTAssertGreaterThan(store.categoryPaneVersion, version)
        XCTAssertEqual(store.clips.first?.userTitle, "renamed")
    }
}
