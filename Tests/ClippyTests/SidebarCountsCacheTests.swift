import SwiftUI
import XCTest
@testable import Clippy

/// P3: the sidebar counts come from a cached snapshot and must equal the old O(n)
/// computations after every kind of change; the cached theme must follow its inputs.
@MainActor
final class SidebarCountsCacheTests: XCTestCase {
    // MARK: - Reference (the pre-cache implementations)

    private func oldClipCount(_ store: ClipStore, _ categoryID: Int64) -> Int {
        store.membership.values.reduce(0) { $0 + ($1.contains(categoryID) ? 1 : 0) }
    }

    private func oldHistoryCount(_ store: ClipStore) -> Int {
        SidebarCounts.displayedHistoryCount(clipIDs: store.clips.map(\.id), membership: store.membership, query: store.query)
    }

    private func assertCountsMatch(_ store: ClipStore, _ categoryIDs: [Int64], _ message: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        for id in categoryIDs {
            XCTAssertEqual(store.clipCount(inCategory: id), oldClipCount(store, id), "category \(id): \(message)", file: file, line: line)
        }
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), oldHistoryCount(store), "history: \(message)", file: file, line: line)
    }

    private func waitFor(_ description: String, timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let done = expectation(description: description)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
            if condition() { timer.invalidate(); done.fulfill() }
        }
        wait(for: [done], timeout: timeout)
        timer.invalidate()
    }

    // MARK: - Pure snapshot

    func testSnapshotMatchesOldComputation() {
        let membership: [Int64: Set<Int64>] = [1: [10], 2: [], 3: [10, 11], 5: [11]]
        let ids: [Int64?] = [1, 2, 3, 4, nil]
        let snapshot = SidebarCounts.snapshot(clipIDs: ids, membership: membership, version: 7)
        XCTAssertEqual(snapshot.version, 7)
        XCTAssertEqual(snapshot.perCategory[10], 2)
        XCTAssertEqual(snapshot.perCategory[11], 2)
        XCTAssertNil(snapshot.perCategory[12])
        XCTAssertEqual(snapshot.unfiled, SidebarCounts.displayedHistoryCount(clipIDs: ids, membership: membership))
        XCTAssertEqual(snapshot.unfiled, 3)
        XCTAssertEqual(snapshot.total, SidebarCounts.displayedHistoryCount(clipIDs: ids, membership: membership, query: "x"))
    }

    // MARK: - Live store

    func testCountsEqualOldComputationAfterAddPinMoveAndDelete() throws {
        let db = try makeTestDatabase(self)
        for text in ["one", "two", "three"] {
            var clip = makeTextClip(text)
            try db.saveCapturedClip(&clip, cap: 100)
        }
        let work = try db.createCategory(named: "Work", colorHex: "#FF0000", iconKind: .symbol, iconValue: "star")
        let home = try db.createCategory(named: "Home", colorHex: "#00FF00", iconKind: .symbol, iconValue: "house")
        let workID = try XCTUnwrap(work.id)
        let homeID = try XCTUnwrap(home.id)
        let store = ClipStore(database: db)
        waitFor("clips loaded") { store.clips.count == 3 }
        let all = store.clips
        assertCountsMatch(store, [workID, homeID], "initial")
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), 3)

        // Pin (file into Work): each step reads counts first so the cache is warm, then must refresh.
        store.setClip(all[0], inCategory: workID, true)
        waitFor("pinned") { store.isPinned(all[0]) }
        assertCountsMatch(store, [workID, homeID], "after pin")
        XCTAssertEqual(store.clipCount(inCategory: workID), 1)
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), 2)

        // Category move: the same clip joins Home too, another joins Work.
        store.setClip(all[0], inCategory: homeID, true)
        store.setClip(all[1], inCategory: workID, true)
        waitFor("moved") { store.categoryIDs(for: all[0]).contains(homeID) && store.isPinned(all[1]) }
        assertCountsMatch(store, [workID, homeID], "after category move")
        XCTAssertEqual(store.clipCount(inCategory: workID), 2)
        XCTAssertEqual(store.clipCount(inCategory: homeID), 1)

        // Unpin.
        store.setClip(all[0], inCategory: workID, false)
        store.setClip(all[0], inCategory: homeID, false)
        waitFor("unpinned") { !store.isPinned(all[0]) }
        assertCountsMatch(store, [workID, homeID], "after unpin")
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), 2)

        // Add a clip.
        var added = makeTextClip("four")
        try db.saveCapturedClip(&added, cap: 100)
        waitFor("added") { store.clips.count == 4 }
        assertCountsMatch(store, [workID, homeID], "after add")
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), 3)

        // Delete a filed clip and an unfiled one.
        store.delete(all[1])
        store.delete(all[0])
        waitFor("deleted") { store.clips.count == 2 }
        assertCountsMatch(store, [workID, homeID], "after delete")
        XCTAssertEqual(store.clipCount(inCategory: workID), 0)
    }

    func testHistoryCountWhileSearchingCountsEveryClipAndRepeatedReadsHitTheCache() throws {
        let db = try makeTestDatabase(self)
        for text in ["alpha", "beta"] {
            var clip = makeTextClip(text)
            try db.saveCapturedClip(&clip, cap: 100)
        }
        let category = try db.createCategory(named: "Work", colorHex: "#FF0000", iconKind: .symbol, iconValue: "star")
        let store = ClipStore(database: db)
        waitFor("clips loaded") { store.clips.count == 2 }
        let first = try XCTUnwrap(store.clips.first)
        store.setClip(first, inCategory: try XCTUnwrap(category.id), true)
        waitFor("pinned") { store.isPinned(first) }
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), 1)
        let before = store.sidebarCountsSnapshot()
        XCTAssertEqual(store.sidebarCountsSnapshot(), before)
        store.query = "a"
        XCTAssertEqual(SidebarCounts.displayedHistoryCount(store: store), store.clips.count)
        assertCountsMatch(store, [try XCTUnwrap(category.id)], "while searching")
    }

    // MARK: - Theme cache

    func testCachedThemeFollowsEveryInputSetting() {
        let settings = AppSettings.shared
        let saved = (settings.themePreset, settings.accentTheme, settings.customIsDark,
                     settings.customPanelHex, settings.customAccentHex)
        defer {
            settings.themePreset = saved.0
            settings.accentTheme = saved.1
            settings.customIsDark = saved.2
            settings.customPanelHex = saved.3
            settings.customAccentHex = saved.4
        }

        settings.themePreset = .dracula
        let dracula = settings.theme.panel
        XCTAssertEqual(settings.theme.panel, dracula, "a second read serves the cache")
        settings.themePreset = .nord
        XCTAssertNotEqual(settings.theme.panel, dracula, "preset change")

        settings.accentTheme = .blue
        let blue = settings.theme.accent
        settings.accentTheme = .purple
        XCTAssertNotEqual(settings.theme.accent, blue, "accent theme change")

        settings.themePreset = .custom
        settings.customPanelHex = "#112233"
        XCTAssertEqual(settings.theme.panel, parseHexColor("#112233"), "custom panel hex")
        settings.customPanelHex = "#445566"
        XCTAssertEqual(settings.theme.panel, parseHexColor("#445566"), "custom panel hex change")

        settings.customAccentHex = "#778899"
        XCTAssertEqual(settings.theme.accent, parseHexColor("#778899"), "custom accent hex")

        settings.customIsDark = true
        XCTAssertTrue(settings.theme.isDark)
        settings.customIsDark = false
        XCTAssertFalse(settings.theme.isDark, "custom dark switch")
    }
}
