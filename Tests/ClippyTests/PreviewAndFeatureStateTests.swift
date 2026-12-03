import XCTest
@testable import Clippy

@MainActor
final class PreviewAndFeatureStateTests: XCTestCase {
    private func clip(_ text: String, app: String? = "TestApp") -> Clip {
        var clip = makeTextClip(text)
        clip.sourceAppName = app
        return clip
    }

    // MARK: - Auto-file state (cursor-path writes)

    func testFreshFeatureStateHoldsNoAutoFileState() {
        XCTAssertFalse(ClipListFeatureState().hasAutoFileState)
    }

    func testAutoFileStateIsDetectedByClipIDOrItems() {
        var state = ClipListFeatureState()
        state.autoFileClipID = 7
        XCTAssertTrue(state.hasAutoFileState)
        state.autoFileClipID = nil
        XCTAssertFalse(state.hasAutoFileState)
    }

    func testAutoFileOptInDefaultsToOffInThrowawayDefaults() throws {
        let suite = "PreviewAndFeatureStateTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SemanticSearchPreferences(defaults: defaults)
        XCTAssertFalse(preferences.isAutoFileEnabled)
        preferences.isAutoFileEnabled = true
        XCTAssertTrue(preferences.isAutoFileEnabled)
    }

    // MARK: - Memoized search warnings

    func testMemoizedWarningsEqualUnmemoized() {
        let memo = SearchExtrasMemo()
        let queries = ["", "plain words", "kind:bogus", "before:notadate", "size:>zz", "app:safari \"open", "-", "#image", "in:Work after:2025-01-01"]
        for query in queries {
            XCTAssertEqual(memo.warnings(for: query), SearchWarnings.messages(for: query), query)
            // The second call is served from the memo and must agree.
            XCTAssertEqual(memo.warnings(for: query), SearchWarnings.messages(for: query), query)
        }
    }

    func testWarningsFollowTheQueryAfterAChange() {
        let memo = SearchExtrasMemo()
        _ = memo.warnings(for: "kind:bogus")
        XCTAssertEqual(memo.warnings(for: "hello"), SearchWarnings.messages(for: "hello"))
        XCTAssertEqual(memo.warnings(for: "kind:bogus"), SearchWarnings.messages(for: "kind:bogus"))
    }

    // MARK: - Memoized filter flag

    func testMemoizedActiveFiltersEqualUnmemoized() {
        let memo = SearchExtrasMemo()
        let editor = SearchExtrasMemo.filterEditor(categories: [])
        for query in ["", "   ", "kind:image", "app:safari", "hello", "after:2025-01-01", "-kind:text"] {
            let expected = !editor.filter(of: query).isEmpty
            XCTAssertEqual(memo.hasActiveFilters(query: query, categories: []), expected, query)
            XCTAssertEqual(memo.hasActiveFilters(query: query, categories: []), expected, query)
        }
    }

    // MARK: - Memoized app names

    func testMemoizedAppNamesEqualUnmemoized() {
        let memo = SearchExtrasMemo()
        var clips = [clip("a", app: "Safari"), clip("b", app: "Notes"), clip("c", app: "safari"), clip("d", app: nil)]
        for index in clips.indices { clips[index].id = Int64(index + 1) }
        let stamp = SearchExtrasMemo.ClipsStamp(version: 1, count: clips.count, firstID: clips.first?.id, lastID: clips.last?.id)
        let expected = SearchExtrasMemo.distinctAppNames(in: clips)
        XCTAssertEqual(memo.appNames(stamp: stamp, clips: clips), expected)
        XCTAssertEqual(memo.appNames(stamp: stamp, clips: clips), expected)
        XCTAssertFalse(expected.isEmpty)
    }

    func testAppNamesRecomputeWhenTheStampChanges() {
        let memo = SearchExtrasMemo()
        var first = [clip("a", app: "Safari")]
        first[0].id = 1
        let firstStamp = SearchExtrasMemo.ClipsStamp(version: 1, count: 1, firstID: 1, lastID: 1)
        XCTAssertEqual(memo.appNames(stamp: firstStamp, clips: first), ["Safari"])
        var second = [clip("b", app: "Notes"), first[0]]
        second[0].id = 2
        let secondStamp = SearchExtrasMemo.ClipsStamp(version: 2, count: 2, firstID: 2, lastID: 1)
        XCTAssertEqual(memo.appNames(stamp: secondStamp, clips: second), SearchExtrasMemo.distinctAppNames(in: second))
    }

    // MARK: - Preview column

    func testPreviewColumnScrollAnchorIsNotAClipIdentity() {
        XCTAssertFalse(ClipPreviewColumn.topAnchorID.isEmpty)
    }

    func testSensitiveClipTitleNeverShowsContent() {
        let secret = clip("hunter2")
        let item = ClipPreviewProvider.item(for: secret, isSensitive: { _ in true })
        XCTAssertEqual(ClipPreviewColumn.title(for: secret, item: item, sensitive: true), "Sensitive clip")
    }
}
