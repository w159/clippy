import GRDB
import XCTest
@testable import Clippy

/// Free text matches what the card shows (title or source app name) and what it holds
/// (bundle id, file path), and `#word` is text-or-app. Each test names the pre-fix line
/// (`git show HEAD:Sources/Clippy/Storage/ClipDatabase+Search.swift`) that made it fail.
final class SearchVisibleNameTests: XCTestCase {
    private func clip(_ text: String, app: String = "Notes", bundle: String? = nil, title: String? = nil,
                      path: String? = nil, at date: Date = Date()) -> Clip {
        var clip = makeTextClip(text, createdAt: date)
        clip.sourceAppName = app
        clip.sourceAppBundleID = bundle ?? "com.test.\(app.lowercased())"
        clip.userTitle = title
        if let path {
            clip.contentKind = .file
            clip.filePath = path
        }
        return clip
    }

    @discardableResult
    private func add(_ db: ClipDatabase, _ clip: Clip) throws -> Int64 {
        var copy = clip
        try db.saveCapturedClip(&copy, cap: 10_000)
        return try db.dbQueue.read { try Int64.fetchOne($0, sql: "SELECT MAX(id) FROM clips")! }
    }

    private func texts(_ db: ClipDatabase, _ query: String, limit: Int = 50) throws -> [String] {
        try db.search(matching: query, limit: limit).clips.map(\.contentText)
    }

    // Pre-fix: containsClause (HEAD line ~262-275) only ORs contentText/userTitle/ocrText, so
    // free text "safari"/"Saf" never looked at sourceAppName or sourceAppBundleID.
    func testAppNameIsFreeText() throws {
        let db = try makeTestDatabase(self)
        try add(db, clip("unrelated words", app: "Safari", bundle: "com.apple.Safari"))
        try add(db, clip("hello", app: "Notes"))
        XCTAssertEqual(try texts(db, "safari"), ["unrelated words"])
        XCTAssertEqual(try texts(db, "Saf"), ["unrelated words"])
        XCTAssertEqual(try texts(db, "app:safari"), ["unrelated words"])
    }

    // Pre-fix: same containsClause (HEAD line ~262-275) - an untitled card shows its app name
    // ("Visual Studio Code") but "studio code" matched nothing; a title only matched via userTitle.
    func testVisibleNameMatchesUntitledAndTitledClips() throws {
        let db = try makeTestDatabase(self)
        try add(db, clip("snippet one", app: "Visual Studio Code"))
        try add(db, clip("snippet two", app: "Notes", title: "Q3 budget"))
        try add(db, clip("snippet three", app: "Notes"))
        XCTAssertEqual(try texts(db, "studio code"), ["snippet one"])
        XCTAssertEqual(try texts(db, "budget"), ["snippet two"])
    }

    // Guard for old stores: rows written before the app/path columns were searchable must be
    // found by a middle word and a prefix after a full migration (FTS rebuild + fragment LIKE).
    // Pre-fix this passes on the text columns alone (HEAD line ~270-272); it protects the new
    // clause list from breaking migrated rows.
    func testOldStoreContentsSearchableAfterMigration() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clippy-vis-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("old.sqlite")
        let old = try DatabaseQueue(path: url.path)
        try ClipDatabase.makeMigrator().migrate(old, upTo: "v3-image-clips")
        try old.write { conn in
            try conn.execute(sql: """
                INSERT INTO clips (contentText, typeIdentifier, createdAt, contentKind)
                VALUES ('the quarterly invoice for acme corporation', 'public.utf8-plain-text', ?, 'text')
                """, arguments: [Date()])
        }
        try old.close()

        let db = try ClipDatabase(databaseURL: url, mediaDirectory: dir.appendingPathComponent("media"))
        XCTAssertEqual(try texts(db, "invoice"), ["the quarterly invoice for acme corporation"])
        XCTAssertEqual(try texts(db, "corpor"), ["the quarterly invoice for acme corporation"])
    }

    // Pre-fix: no app/path LIKEs in containsClause (HEAD line ~270-272) and passesResidual used
    // only three haystacks; this guards that six LIKE columns still find the oldest of 5000 rows
    // in time (the 2s bound is the budget for the wider scan).
    func testOldestOf5000ClipsIsFoundQuickly() throws {
        let db = try makeTestDatabase(self)
        let words = ["invoice", "meeting", "swift", "clipboard", "report", "budget", "error", "server",
                     "alpha", "bravo", "charlie", "delta"]
        let now = Date()
        let count = 5_000
        try db.dbQueue.write { conn in
            for index in 0..<count {
                let isOldest = index == count - 1
                let body = (0..<8).map { words[(index &* 31 &+ $0 &* 7) % words.count] }.joined(separator: " ")
                var clip = makeTextClip(isOldest ? body + " zyxquuxel" : body + " #\(index)",
                                        createdAt: now.addingTimeInterval(-Double(index)))
                try clip.insert(conn)
            }
        }
        let start = ContinuousClock.now
        let found = try texts(db, "zyxquuxel")
        let parts = (ContinuousClock.now - start).components
        let ms = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        print("PERFMEASURE search.oldest.5000.ms \(ms) ms")
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.hasSuffix("zyxquuxel") == true)
        XCTAssertLessThan(ms, 2000)
    }

    // Pre-fix: containsClause (HEAD line ~262-275) had no `COALESCE(clips.filePath, '')` LIKE.
    func testFilePathIsFreeText() throws {
        let db = try makeTestDatabase(self)
        try add(db, clip("quarterly summary", path: "/Users/x/Documents/Report-2026.pdf"))
        try add(db, clip("other file", path: "/Users/x/Documents/Notes.txt"))
        XCTAssertEqual(try texts(db, "report-2026"), ["quarterly summary"])
    }

    // Pre-fix: HEAD lines ~188-190 turned every plain `#word` into an app-only filter
    // (appPredicate), so "#4521" and "#todo" never matched clip text; "-#todo" (HEAD line ~193)
    // excluded by app only, so the text "buy milk #todo" was not excluded.
    func testHashWordMatchesTextAndNegationExcludesIt() throws {
        let db = try makeTestDatabase(self)
        try add(db, clip("Invoice #4521"))
        try add(db, clip("buy milk #todo"))
        try add(db, clip("plain note"))
        XCTAssertEqual(try texts(db, "#4521"), ["Invoice #4521"])
        XCTAssertEqual(try texts(db, "#todo"), ["buy milk #todo"])
        XCTAssertFalse(try texts(db, "-#todo").contains("buy milk #todo"))
        XCTAssertEqual(Set(try texts(db, "-#todo")), ["Invoice #4521", "plain note"])
    }
}
