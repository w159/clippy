import Foundation
import XCTest
@testable import Clippy

/// `ClipCursorModel` keeps one `RowSelectionFlags` per row. After any commit the flags must equal what the
/// old per-row `isSelected` expression computed (the multi-selection, else the cursor row), and a plain
/// cursor move may touch only the old and the new cursor row.
@MainActor
final class ClipCursorModelTests: XCTestCase {
    /// Deterministic generator so a failing sequence replays.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func makeClips(_ count: Int) -> [Clip] {
        (1...count).map { value in
            var clip = makeTextClip("clip \(value)", createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(value)))
            clip.id = Int64(value)
            return clip
        }
    }

    private func flagState(_ model: ClipCursorModel, _ id: Int64) -> [Bool] {
        let flags = model.rowState(for: id)
        return [flags.isSelected, flags.isCursor]
    }

    private func assertFlags(_ model: ClipCursorModel, order: [Int64], index: Int, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let cursorID = order[index]
        let expected: Set<Int64> = model.published.isEmpty ? [cursorID] : model.published
        XCTAssertEqual(model.cursorID, cursorID, message, file: file, line: line)
        XCTAssertEqual(model.cursorIndex, index, message, file: file, line: line)
        XCTAssertEqual(model.multiCount, model.published.count, message, file: file, line: line)
        for id in order {
            let flags = model.rowState(for: id)
            XCTAssertEqual(flags.isSelected, expected.contains(id), "isSelected of \(id): \(message)", file: file, line: line)
            XCTAssertEqual(flags.isCursor, id == cursorID, "isCursor of \(id): \(message)", file: file, line: line)
        }
    }

    func testFlagsMatchTheSelectionAfterRandomMoveExtendAndSelectAllSequences() {
        let clips = makeClips(30)
        let order = clips.compactMap(\.id)
        let model = ClipCursorModel()
        // Live rows hold their flags before any selection exists; later commits must reach them.
        for id in order { _ = model.rowState(for: id) }
        model.commit(index: 0, clips: clips, published: [])
        var range = RangeSelectionModel()
        var generator = SeededGenerator(state: 42)
        var index = 0
        for step in 0..<400 {
            range.adopt(published: model.published, cursor: model.cursorID)
            switch Int.random(in: 0..<10, using: &generator) {
            case 0:
                range.selectAll(order: order)
            case 1:
                range.collapseToCursor()
            case 2:
                if let id = model.cursorID { range.toggle(id) }
            case 3, 4, 5:
                index = Int.random(in: 0..<clips.count, using: &generator)
                range.extend(to: order[index], order: order)
            default:
                index = Int.random(in: 0..<clips.count, using: &generator)
                range.reset(to: order[index])
            }
            model.commit(index: index, clips: clips, published: range.published)
            assertFlags(model, order: order, index: index, "step \(step)")
        }
    }

    func testFlagsCreatedAfterTheCommitStartInTheCurrentState() {
        let clips = makeClips(10)
        let order = clips.compactMap(\.id)
        let model = ClipCursorModel()
        model.commit(index: 4, clips: clips, published: [3, 4, 5])
        assertFlags(model, order: order, index: 4, "late flags")
        model.commit(index: 6, clips: clips, published: [])
        assertFlags(model, order: order, index: 6, "late flags after a collapse")
    }

    func testAPlainMoveFlipsExactlyTheOldAndTheNewRow() {
        let clips = makeClips(50)
        let order = clips.compactMap(\.id)
        let model = ClipCursorModel()
        for id in order { _ = model.rowState(for: id) }
        model.commit(index: 10, clips: clips, published: [])

        var before: [Int64: [Bool]] = [:]
        for id in order { before[id] = flagState(model, id) }
        let writesBefore = model.flagWrites
        model.commit(index: 11, clips: clips, published: [])

        let changedRows = order.filter { before[$0] != flagState(model, $0) }
        XCTAssertEqual(Set(changedRows), [order[10], order[11]], "only the old and the new cursor row change")
        // Two rows, each flipping isSelected and isCursor.
        XCTAssertEqual(model.flagWrites - writesBefore, 4)
        assertFlags(model, order: order, index: 11, "after the move")
    }

    func testRepeatingACommitWritesNothing() {
        let clips = makeClips(10)
        let model = ClipCursorModel()
        for clip in clips { if let id = clip.id { _ = model.rowState(for: id) } }
        model.commit(index: 2, clips: clips, published: [])
        let writes = model.flagWrites
        model.commit(index: 2, clips: clips, published: [])
        XCTAssertEqual(model.flagWrites, writes)
    }

    func testExtendingByOneRowFlipsAtMostThreeRows() {
        let clips = makeClips(50)
        let order = clips.compactMap(\.id)
        let model = ClipCursorModel()
        for id in order { _ = model.rowState(for: id) }
        var range = RangeSelectionModel()
        range.reset(to: order[5])
        model.commit(index: 5, clips: clips, published: range.published)
        var before: [Int64: [Bool]] = [:]
        for id in order { before[id] = flagState(model, id) }
        range.extend(to: order[6], order: order)
        model.commit(index: 6, clips: clips, published: range.published)
        let changed = order.filter { before[$0] != flagState(model, $0) }
        XCTAssertLessThanOrEqual(changed.count, 3)
        XCTAssertEqual(model.multiCount, 2)
    }

    func testHoverFlagFollowsThePointerAndLeavingAnotherRowKeepsIt() {
        let model = ClipCursorModel()
        let first = model.rowState(for: 1)
        let second = model.rowState(for: 2)
        model.hoverChanged(id: 1, inside: true)
        XCTAssertTrue(first.isHovered)
        model.hoverChanged(id: 2, inside: true)
        XCTAssertFalse(first.isHovered)
        XCTAssertTrue(second.isHovered)
        model.hoverChanged(id: 1, inside: false)
        XCTAssertTrue(second.isHovered, "leaving a row that is no longer hovered changes nothing")
        XCTAssertEqual(model.hoveredClipID, 2)
        model.hoverChanged(id: 2, inside: false)
        XCTAssertFalse(second.isHovered)
        XCTAssertNil(model.hoveredClipID)
    }

    func testResetClearsTheCursorAndTheSelection() {
        let clips = makeClips(5)
        let order = clips.compactMap(\.id)
        let model = ClipCursorModel()
        for id in order { _ = model.rowState(for: id) }
        model.commit(index: 3, clips: clips, published: [2, 3, 4])
        model.reset()
        XCTAssertNil(model.cursorID)
        XCTAssertNil(model.cursorClip)
        XCTAssertNil(model.anchoredClipID)
        XCTAssertEqual(model.multiCount, 0)
        XCTAssertTrue(model.published.isEmpty)
        for id in order {
            XCTAssertFalse(model.rowState(for: id).isSelected)
            XCTAssertFalse(model.rowState(for: id).isCursor)
        }
    }

    func testCommitFollowsTheCursorClipAndAnchorsIt() {
        var clips = makeClips(5)
        let model = ClipCursorModel()
        model.commit(index: 2, clips: clips, published: [])
        XCTAssertEqual(model.cursorClip?.id, 3)
        XCTAssertEqual(model.anchoredClipID, 3)
        // A content change under the cursor reaches the preview.
        clips[2].userTitle = "Renamed"
        model.commit(index: 2, clips: clips, published: [], updateAnchor: false)
        XCTAssertEqual(model.cursorClip?.userTitle, "Renamed")
        // An index past the end leaves no cursor clip.
        model.commit(index: 9, clips: clips, published: [], updateAnchor: false)
        XCTAssertNil(model.cursorClip)
        XCTAssertNil(model.cursorID)
    }

    // MARK: - Inspector pacing

    func testTheInspectorFollowsSeparatePressesAtOnce() {
        let clips = makeClips(5)
        let model = ClipCursorModel()
        let start = ContinuousClock.now
        model.inspect(clips[0], now: start)
        XCTAssertEqual(model.inspectedClip?.id, 1)
        // 90 ms is the default key repeat: every clip is shown.
        for step in 1..<5 {
            model.inspect(clips[step], now: start + .milliseconds(90 * step))
            XCTAssertEqual(model.inspectedClip?.id, clips[step].id)
        }
    }

    func testTheInspectorSkipsClipsPassedInAFastRepeatAndEndsOnTheCursorClip() async throws {
        let clips = makeClips(5)
        let model = ClipCursorModel()
        for index in 0..<5 { model.commit(index: index, clips: clips, published: []) }
        XCTAssertEqual(model.cursorClip?.id, 5, "the cursor itself never waits")
        XCTAssertEqual(model.inspectedClip?.id, 1, "clips passed within the interval are skipped")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.inspectedClip?.id, 5, "the clip the cursor stopped on is shown without another key")
    }

    func testAnEditAndAnEmptyListReachTheInspectorAtOnce() {
        var clips = makeClips(3)
        let model = ClipCursorModel()
        model.commit(index: 0, clips: clips, published: [])
        clips[0].userTitle = "Edited"
        model.commit(index: 0, clips: clips, published: [])
        XCTAssertEqual(model.inspectedClip?.userTitle, "Edited")
        model.commit(index: 1, clips: clips, published: [])
        model.reset()
        XCTAssertNil(model.inspectedClip)
    }

    // MARK: - Follow-up: cursor clip refresh, flag pruning, auto-file state

    func testCursorClipRefreshesWhenTheSameIDChangesContentAndTheRowShifts() {
        var clips = makeClips(5)
        let model = ClipCursorModel()
        model.commit(index: 2, clips: clips, published: [])
        // A new capture lands above and the cursor clip (id 3) is edited in the same pulse.
        clips[2].userTitle = "Edited"
        var newTop = makeTextClip("new")
        newTop.id = 99
        let updated = [newTop] + clips
        model.commit(index: 3, clips: updated, published: [], updateAnchor: false)
        XCTAssertEqual(model.cursorID, 3)
        XCTAssertEqual(model.cursorClip?.userTitle, "Edited")
    }

    func testPruneKeepsOnlyFlagsOfPresentIDsPlusTheCursorAndHoverRows() {
        let clips = makeClips(10)
        let model = ClipCursorModel()
        for id in 1...10 { _ = model.rowState(for: Int64(id)) }
        model.commit(index: 0, clips: clips, published: [])
        model.hoverChanged(id: 2, inside: true)
        XCTAssertEqual(model.flagCount, 10)
        model.prune(keeping: [4, 5, 6])
        // 4, 5, 6 present; 1 is the cursor row; 2 is hovered.
        XCTAssertEqual(model.flagCount, 5)
        // A pruned row that comes back gets flags built from the current state.
        XCTAssertFalse(model.rowState(for: 9).isSelected)
        XCTAssertTrue(model.rowState(for: 1).isCursor)
    }

    func testAutoFileStateWritesOnlyOnChange() {
        let model = ClipCursorModel()
        model.setAutoFile(clipID: nil, items: [])
        XCTAssertNil(model.autoFileClipID)
        XCTAssertTrue(model.autoFileItems.isEmpty)
        model.setAutoFile(clipID: 7, items: [], contentKey: "k")
        XCTAssertEqual(model.autoFileClipID, 7)
        XCTAssertEqual(model.autoFileContentKey, "k")
        model.reset()
        XCTAssertNil(model.autoFileClipID)
    }
}
