import XCTest
@testable import Clippy

/// What a user expects a search to do: real matches first, nothing unrelated, typos forgiven, the match visible.
final class SearchRelevanceTests: CaptureTestCase {
    private func add(_ db: ClipDatabase, _ text: String, app: String? = nil, bundle: String? = nil,
                     title: String? = nil, age: TimeInterval = 0) throws {
        var clip = makeTextClip(text, createdAt: Date().addingTimeInterval(-1000 - age))
        clip.sourceAppName = app
        clip.sourceAppBundleID = bundle
        clip.userTitle = title
        try db.dbQueue.write { try clip.insert($0) }
    }

    private func texts(_ db: ClipDatabase, _ query: String, limit: Int = 50) throws -> [String] {
        try db.search(matching: query, limit: limit).clips.map(\.contentText)
    }

    /// "com" matched 645 of 651 clips of a real history, all but 234 only through "com.vendor.app".
    func testBundleIdentifierIsNotFreeText() throws {
        let db = try makeTestDatabase(self)
        try add(db, "compile the report", app: "Notes", bundle: "com.apple.Notes")
        try add(db, "lunch at noon", app: "Notes", bundle: "com.apple.Notes")
        XCTAssertEqual(try texts(db, "com"), ["compile the report"])
        XCTAssertEqual(try texts(db, "app:com.apple").count, 2, "the app filter still reads the bundle id")
        XCTAssertEqual(try texts(db, "-com"), ["lunch at noon"])
    }

    func testOrderIsTitleThenWordsThenFragmentsThenSourceApp() throws {
        let db = try makeTestDatabase(self)
        try add(db, "copied from there", app: "Slack", age: 0)
        try add(db, "xslackx inside a word", app: "Notes", age: 1)
        try add(db, "ask in slack", app: "Notes", age: 2)
        try add(db, "body", app: "Notes", title: "Slack token rotation", age: 3)
        let expected = ["body", "ask in slack", "xslackx inside a word", "copied from there"]
        XCTAssertEqual(try texts(db, "slack"), expected)
        for limit in 1...4 { XCTAssertEqual(try texts(db, "slack", limit: limit), Array(expected.prefix(limit))) }
    }

    func testOneWordMayMatchTheAppAndAnotherTheText() throws {
        let db = try makeTestDatabase(self)
        try add(db, "invoice due friday", app: "Microsoft Teams")
        try add(db, "invoice from mail", app: "Mail")
        XCTAssertEqual(try texts(db, "teams invoice"), ["invoice due friday"])
    }

    func testOneOrTwoLettersMatchWordStartsOnly() throws {
        let db = try makeTestDatabase(self)
        try add(db, "git status", app: "iTerm2")
        try add(db, "digital signage", app: "Edge")
        XCTAssertEqual(try texts(db, "gi"), ["git status"])
        XCTAssertFalse(SearchHighlight.contains("digital signage", "gi"))
        XCTAssertTrue(SearchHighlight.contains("a (git) b", "gi"))
        XCTAssertEqual(SearchHighlight.ranges(in: "digital git", for: "gi").count, 1)
        // Scripts without spaces still match inside a run of text.
        try add(db, "\u{4f1a}\u{8bae}\u{8bb0}\u{5f55}")
        XCTAssertEqual(try texts(db, "\u{8bb0}\u{5f55}").count, 1)
    }

    func testCorrectionFindsTheNearestIndexedWord() throws {
        let db = try makeTestDatabase(self)
        try add(db, "invoice due friday")
        try add(db, "powershell script for the server")
        XCTAssertEqual(try db.correctedQuery(for: "invioce"), "invoice")
        XCTAssertEqual(try db.correctedQuery(for: "powrshel script"), "powershell script")
        XCTAssertEqual(try db.correctedQuery(for: "#text invioce friday"), "#text invoice friday")
        XCTAssertNil(try db.correctedQuery(for: "invoice"), "a word that occurs is never changed")
        XCTAssertNil(try db.correctedQuery(for: "shel"), "nor one that occurs inside another")
        XCTAssertNil(try db.correctedQuery(for: "zzqxv"), "nothing close: no results is the honest answer")
        XCTAssertNil(try db.correctedQuery(for: "\"invioce\""), "quoted text is literal")
    }

    func testEditDistance() {
        XCTAssertEqual(EditDistance.between("invioce", "invoice"), 1)
        XCTAssertEqual(EditDistance.between("server", "sever"), 1)
        XCTAssertEqual(EditDistance.between("kitten", "sitting"), 3)
        XCTAssertEqual(EditDistance.between("", "abc"), 3)
    }

    func testSnippetShowsAMatchDeepInALongClip() {
        let text = String(repeating: "filler words here ", count: 40) + "the needle\n  is here"
        let parsed = ClipQueryParser.parse("needle")
        let line = SearchHighlight.snippet(of: text, for: parsed)
        XCTAssertEqual(line?.contains("the needle is here"), true)
        XCTAssertEqual(line?.hasPrefix("\u{2026}"), true)
        XCTAssertNil(SearchHighlight.snippet(of: "needle first", for: parsed), "already visible")
        XCTAssertEqual(SearchHighlight.snippet(of: "needle first", for: parsed, visible: 0), "needle first", "nothing was cut")
        XCTAssertNil(SearchHighlight.snippet(of: "nothing", for: parsed))
    }

    /// A nonsense query scored every one of 639 real clips over the similarity floor, so search by meaning
    /// turned each search into the whole history. Keyword results must come back exactly as ranked.
    func testSemanticPassNeverReordersOrPadsKeywordResults() {
        struct SameVector: TextEmbedder {
            func vector(for text: String) -> [Float]? { [1, 1] }
            func embedding(for text: String) -> LanguageVector? { LanguageVector(vector: [1, 1], language: "en") }
        }
        let engine = SemanticSearch(embedder: SameVector(), cache: EmbeddingCache(fileURL: nil, revision: 0))
        let candidates = (1...50).map { SemanticCandidate(id: Int64($0), text: "clip \($0)", isSensitive: false) }
        engine.index(candidates)
        let hits = engine.hybridSearch(query: "a b c", ftsRankedIDs: [40, 3, 21], candidates: candidates, availability: .ready)
        XCTAssertEqual(hits.map(\.clipID), [40, 3, 21])
        let related = engine.hybridSearch(query: "a b c", ftsRankedIDs: [], candidates: candidates, availability: .ready)
        XCTAssertEqual(related.count, SemanticSearch.relatedLimit)
        XCTAssertFalse(SemanticSearchGate.shouldRun(query: "invoice", optedIn: true), "a lookup, not a description")
        XCTAssertTrue(SemanticSearchGate.shouldRun(query: "notes about the move", optedIn: true))
    }
}
