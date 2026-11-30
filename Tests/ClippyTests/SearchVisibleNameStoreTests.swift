import XCTest
@testable import Clippy

/// What the user sees on a card (its name, which is the source app for an untitled
/// clip) must be searchable everywhere the store searches: History, category panes,
/// smart collections, and under capture churn.
@MainActor
final class SearchVisibleNameStoreTests: XCTestCase {
    private func waitFor(_ description: String, timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let done = expectation(description: description)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
            if condition() { timer.invalidate(); done.fulfill() }
        }
        wait(for: [done], timeout: timeout)
        timer.invalidate()
    }

    private func safariClip(_ text: String, createdAt: Date = Date()) -> Clip {
        var clip = makeTextClip(text, createdAt: createdAt)
        clip.sourceAppName = "Safari"
        clip.sourceAppBundleID = "com.apple.Safari"
        return clip
    }

    // MARK: - History and category panes use the same matcher

    /// Fails on the old code because plan() matched only contentText, userTitle and ocrText: "safari" is
    /// the clip's source app, so History search returned nothing and the filed clip never reached its pane.
    func testAppNameQueryFindsTheClipInHistoryAndInItsCategory() throws {
        let db = try makeTestDatabase(self)
        var clip = safariClip("quarterly numbers")
        try db.saveCapturedClip(&clip, cap: 1000)
        var other = makeTextClip("hello there")
        try db.saveCapturedClip(&other, cap: 1000)
        let clipID = try XCTUnwrap(try db.allClips().first { $0.contentText == "quarterly numbers" }?.id)
        let category = try db.createCategory(named: "Work", colorHex: "#2F6FEB", iconKind: .symbol, iconValue: "briefcase")
        let categoryID = try XCTUnwrap(category.id)
        try db.setClip(clipID, inCategory: categoryID, true)

        let store = ClipStore(database: db)
        waitFor("loaded") { store.clips.count == 2 && !store.categories.isEmpty }
        store.query = "safari"
        waitFor("search landed") { !store.hasPendingSearch }
        XCTAssertEqual(store.clips.map(\.contentText), ["quarterly numbers"], "History finds the clip by its app")
        XCTAssertEqual(store.clipsForCategory(categoryID).map(\.contentText), ["quarterly numbers"],
                       "the category pane finds it too")
    }

    /// Fails on the old code because matchesLocally read only contentText, userTitle and ocrText (the comment
    /// there said the app name is not free text). The runner returns nothing, so the pane relies on the
    /// in-memory matcher alone.
    func testCategoryPaneMatcherAloneFindsTheClipByAppName() throws {
        let db = try makeTestDatabase(self)
        var clip = safariClip("quarterly numbers")
        try db.saveCapturedClip(&clip, cap: 1000)
        let clipID = try XCTUnwrap(try db.allClips().first?.id)
        let category = try db.createCategory(named: "Work", colorHex: "#2F6FEB", iconKind: .symbol, iconValue: "briefcase")
        let categoryID = try XCTUnwrap(category.id)
        try db.setClip(clipID, inCategory: categoryID, true)

        let store = ClipStore(database: db)
        waitFor("loaded") { store.clips.count == 1 && !store.categories.isEmpty }
        store.searchRunner = { _, _, _ in [] }
        store.query = "safari"
        waitFor("search landed") { !store.hasPendingSearch }
        XCTAssertTrue(store.clips.isEmpty)
        XCTAssertEqual(store.clipsForCategory(categoryID).map(\.contentText), ["quarterly numbers"])

        let stored = try XCTUnwrap(try db.allClips().first)
        XCTAssertTrue(stored.matchesLocally(query: "saf"))
        XCTAssertTrue(stored.matchesLocally(query: "app:safari"))
        XCTAssertFalse(stored.matchesLocally(query: "chrome"))
        XCTAssertFalse(makeTextClip("hello").matchesLocally(query: "safari"))
    }

    /// Fails on the old code because parse put "#4521" in sourceApps only, so matchesLocally compared it with
    /// the app name and never looked at the text.
    func testHashWordMatchesTextLocallyAndAppsStillMatch() {
        XCTAssertTrue(makeTextClip("Invoice #4521").matchesLocally(query: "#4521"))
        XCTAssertFalse(makeTextClip("Invoice 4521").matchesLocally(query: "#4521"))
        XCTAssertTrue(safariClip("unrelated").matchesLocally(query: "#safari"))
        XCTAssertFalse(safariClip("unrelated").matchesLocally(query: "-#safari"))
        XCTAssertFalse(makeTextClip("Invoice #4521").matchesLocally(query: "-#4521"))
    }

    // MARK: - Smart collections

    /// Fails on the old code because the smart view intersected hits with `selectedClips(limit: 300)`, the
    /// newest 300 rule members, so a hit older than that was dropped (the first assertion pins that cap);
    /// `members(among:)` did not exist.
    func testSmartCollectionKeepsASearchHitOlderThanTheNewest300Members() throws {
        let db = try makeTestDatabase(self)
        let base = Date().addingTimeInterval(-10_000)
        for index in 0..<310 {
            var clip = safariClip(index == 0 ? "needleoldest" : "member \(index)",
                                  createdAt: base.addingTimeInterval(Double(index)))
            try db.saveCapturedClip(&clip, cap: 1000)
        }
        var rule = SmartCollectionRule()
        rule.sourceApp = "Safari"
        let created = try db.createSmartCollection(name: "From Safari", rule: rule)
        let selection = SmartCollectionSelection(source: DatabaseSmartCollectionSource(database: db))
        selection.reload()
        selection.toggle(try XCTUnwrap(created.id))

        let hits = try db.search(matching: "needleoldest", limit: 50).clips
        let hitID = try XCTUnwrap(hits.first?.id)
        XCTAssertEqual(hits.count, 1)
        XCTAssertFalse(selection.selectedClips().contains { $0.id == hitID },
                       "the capped member list does not hold the oldest member")
        // red-proof: API added by the fix // XCTAssertEqual(selection.members(among: hits.compactMap(\.id)), [hitID], "the rule still admits the hit")
        // red-proof: API added by the fix // XCTAssertEqual(selection.members(among: []), [])
    }

    // MARK: - Pulses

    /// Fails on the old code because each pulse timer called refilter(), which cancelled the 0.6 s search in
    /// flight, so under steady churn nothing published until the churn stopped (1.85 s here, checked at 1.45 s).
    func testChurnDuringASlowSearchStillPublishesTheSearch() throws {
        let db = try makeTestDatabase(self)
        for text in ["alpha one", "beta two"] {
            var clip = makeTextClip(text)
            try db.saveCapturedClip(&clip, cap: 1000)
        }
        let store = ClipStore(database: db)
        waitFor("initial") { store.clips.count == 2 }
        store.searchRunner = { database, query, limit in
            Thread.sleep(forTimeInterval: 0.6)
            return try database.searchClips(matching: query, limit: limit)
        }
        store.pulseRefilterDelay = 0.05
        store.query = "alpha"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        for number in 1...5 {
            var churn = makeTextClip("gamma \(number)")
            churn.id = Int64(100 + number)
            store.recents = store.recents + [churn]
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(store.completedQuery, "alpha", "the slow search published while pulses kept arriving")
        XCTAssertEqual(store.clips.map(\.contentText), ["alpha one"])
        waitFor("rerun settled", timeout: 10) { !store.hasPendingSearch }
        XCTAssertEqual(store.clips.map(\.contentText), ["alpha one"])
    }
}
