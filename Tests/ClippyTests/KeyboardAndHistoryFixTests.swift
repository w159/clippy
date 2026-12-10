import AppKit
import GRDB
import XCTest
@testable import Clippy

/// Keyboard and history fixes: paging older history, delete/undo ordering and failure handling,
/// and the shortcut guards for the search field.
@MainActor
final class KeyboardAndHistoryFixTests: XCTestCase {
    // MARK: - Helpers

    private func execute(_ sql: String, on db: ClipDatabase) throws {
        try db.dbQueue.write { try $0.execute(sql: sql) }
    }

    private func insertClips(_ count: Int, into db: ClipDatabase) throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        try db.dbQueue.write { conn in
            for i in 0..<count {
                try conn.execute(sql: """
                    INSERT INTO clips (contentText, typeIdentifier, createdAt, contentKind)
                    VALUES (?, 'public.utf8-plain-text', ?, 'text')
                    """, arguments: ["clip \(i)", base.addingTimeInterval(Double(i))])
            }
        }
    }

    /// A store over `count` clips with the 300-clip resident window loaded.
    private func makePagedStore(clipCount: Int) async throws -> ClipStore {
        try await makePagedStoreAndDatabase(clipCount: clipCount).0
    }

    private func makePagedStoreAndDatabase(clipCount: Int) async throws -> (ClipStore, ClipDatabase) {
        let db = try makeTestDatabase(self)
        try insertClips(clipCount, into: db)
        let store = ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name(UUID().uuidString)))
        for _ in 0..<200 where store.recents.count < 300 { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertEqual(store.recents.count, 300)
        return (store, db)
    }

    private func makeStore(with texts: [String]) throws -> (ClipStore, ClipDatabase, [Clip]) {
        let db = try makeTestDatabase(self)
        for text in texts { _ = try db.insertTextClip(text, sourceAppName: "Test") }
        let store = ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name(UUID().uuidString)))
        return (store, db, try db.allClips())
    }

    // MARK: - Older history paging (A5, fb8a A10)

    /// Old code: nothing called loadOlder, so the list stopped at 300. `requestOlderPage` is the entry the
    /// keyboard and the list foot use; each call appends one page until the oldest clip is shown.
    func testRequestOlderPageAppendsPagesUntilTheOldestClip() async throws {
        let store = try await makePagedStore(clipCount: 520)
        try await XCTUnwrap(store.requestOlderPage()).value
        XCTAssertEqual(store.clips.count, 400)
        XCTAssertTrue(store.hasMoreOlder)
        try await XCTUnwrap(store.requestOlderPage()).value
        XCTAssertEqual(store.clips.count, 500)
        try await XCTUnwrap(store.requestOlderPage()).value
        XCTAssertEqual(store.clips.count, 520)
        XCTAssertFalse(store.hasMoreOlder)
        XCTAssertNil(store.requestOlderPage(), "nothing older is left, so no further load starts")
    }

    func testRequestOlderPageDoesNothingWhileSearching() async throws {
        let store = try await makePagedStore(clipCount: 320)
        store.query = "clip"
        XCTAssertNil(store.requestOlderPage())
        XCTAssertTrue(store.olderClips.isEmpty)
    }

    func testRequestOlderPageDoesNothingWhenHistoryFitsTheWindow() async throws {
        let (store, _, _) = try makeStore(with: ["a", "b"])
        XCTAssertNil(store.requestOlderPage())
    }

    /// Two loads started together must read one page, not two overlapping ones.
    func testSecondLoadWhileOneIsInFlightIsDropped() async throws {
        let store = try await makePagedStore(clipCount: 520)
        let first = Task { await store.loadOlder() }
        let second = Task { await store.loadOlder() }
        let firstPage = await first.value
        let secondPage = await second.value
        XCTAssertEqual(firstPage.count, 100)
        XCTAssertTrue(secondPage.isEmpty, "a duplicate in-flight load must not run")
        XCTAssertEqual(store.clips.count, 400)
    }

    /// Old code: resetOlder (panel hid) did not cancel a running load, which then re-appended its page.
    func testLoadFinishingAfterResetDropsItsResults() async throws {
        let (store, db) = try await makePagedStoreAndDatabase(clipCount: 520)

        // Hold the page read open: a GRDB barrier blocks new reads until it is released, so the load
        // cannot finish (or even read) before resetOlder() runs. `Task.yield()` was not enough: on the
        // main actor it can resume this same task without running the queued load Task, so the load
        // started only after the reset, ran under the new generation and returned a full page.
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() } // an early exit (e.g. a thrown sleep) must not leave the barrier held
        let writer = db.dbQueue
        DispatchQueue.global().async {
            do {
                try writer.barrierWriteWithoutTransaction { _ in
                    entered.signal()
                    release.wait()
                }
            } catch {
                entered.signal() // unblock the test; the isLoadingOlder assertion then fails loudly
            }
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success, "barrier was not entered")

        let load = Task { await store.loadOlder() }
        for _ in 0..<2000 where !store.isLoadingOlder { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(store.isLoadingOlder)

        store.resetOlder()
        release.signal()
        let page = await load.value

        XCTAssertTrue(page.isEmpty)
        XCTAssertTrue(store.olderClips.isEmpty, "a stale page must not repopulate the released list")
        XCTAssertEqual(store.clips.count, 300)
        XCTAssertTrue(store.hasMoreOlder)
        XCTAssertFalse(store.isLoadingOlder)
        let again = await store.loadOlder()
        XCTAssertEqual(again.count, 100, "after a reset, paging works again")
    }

    func testResetOlderReleasesPagedInClips() async throws {
        let store = try await makePagedStore(clipCount: 420)
        try await XCTUnwrap(store.requestOlderPage()).value
        XCTAssertEqual(store.clips.count, 400)
        store.resetOlder()
        XCTAssertEqual(store.clips.count, 300)
        XCTAssertTrue(store.olderClips.isEmpty)
    }

    /// A failed page waits for the Retry button instead of retrying on every scroll event.
    func testFailedPageBlocksAutomaticLoadsUntilRetry() async throws {
        let store = try await makePagedStore(clipCount: 420)
        store.olderLoadError = "Couldn't load older clips."
        XCTAssertNil(store.requestOlderPage())
        store.retryOlder()
        for _ in 0..<200 where store.clips.count < 400 { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertEqual(store.clips.count, 400)
        XCTAssertNil(store.olderLoadError)
    }

    func testCursorAtTheLastLoadedRowTriggersTheLoad() {
        XCTAssertTrue(OlderHistoryPolicy.cursorTriggersLoad(selection: .history, query: "", cursorIndex: 299, visibleCount: 300))
        XCTAssertFalse(OlderHistoryPolicy.cursorTriggersLoad(selection: .history, query: "", cursorIndex: 250, visibleCount: 300))
        // Grid: any cell of the last row counts.
        XCTAssertTrue(OlderHistoryPolicy.cursorTriggersLoad(selection: .history, query: "", cursorIndex: 297, visibleCount: 300, columns: 3))
        XCTAssertFalse(OlderHistoryPolicy.cursorTriggersLoad(selection: .history, query: "x", cursorIndex: 299, visibleCount: 300))
        XCTAssertFalse(OlderHistoryPolicy.cursorTriggersLoad(selection: .category(1), query: "", cursorIndex: 299, visibleCount: 300))
        XCTAssertFalse(OlderHistoryPolicy.cursorTriggersLoad(selection: .history, query: "", cursorIndex: 0, visibleCount: 0))
    }

    // MARK: - Delete and undo (fb8a A1-A3, 43ed A11)

    /// Old code recorded the undo step before the asynchronous delete ran, so a failed delete left a step
    /// that restored a duplicate of a clip that never went away.
    func testFailedDeleteLeavesNoUndoStep() async throws {
        let (store, db, clips) = try makeStore(with: ["one", "two"])
        try execute("CREATE TRIGGER block_delete BEFORE DELETE ON clips BEGIN SELECT RAISE(ABORT, 'forced'); END", on: db)
        let buffer = ClipUndoBuffer()

        let outcome = await store.deleteRecordingUndo(clips, buffer: buffer)

        XCTAssertEqual(outcome.deletedCount, 0)
        XCTAssertEqual(outcome.failedCount, 2)
        XCTAssertTrue(buffer.isEmpty, "nothing was deleted, so there is nothing to undo")
        XCTAssertEqual(try db.allClips().count, 2)
        let banner = DeleteBannerPolicy.banner(deleted: 0, failed: outcome.failedCount, undoable: 0, tooLarge: 0, unreadable: 0)
        XCTAssertEqual(banner?.level, .failure)
        XCTAssertFalse(banner?.message.hasPrefix("Deleted") ?? true)
    }

    func testPartialDeleteRecordsUndoOnlyForTheDeletedClip() async throws {
        let (store, db, clips) = try makeStore(with: ["keep", "gone"])
        try execute("""
            CREATE TRIGGER block_keep BEFORE DELETE ON clips WHEN OLD.contentText = 'keep'
            BEGIN SELECT RAISE(ABORT, 'forced'); END
            """, on: db)
        let buffer = ClipUndoBuffer()

        let outcome = await store.deleteRecordingUndo(clips, buffer: buffer)

        XCTAssertEqual(outcome.deletedCount, 1)
        XCTAssertEqual(outcome.failedCount, 1)
        XCTAssertEqual(outcome.undoableCount, 1)
        XCTAssertEqual(buffer.steps.first?.map(\.clip.contentText), ["gone"])

        let batch = try XCTUnwrap(buffer.popLast())
        let restored = await buffer.restoreBatch(batch, into: db)
        XCTAssertEqual(restored.restored, 1)
        XCTAssertEqual(Set(try db.allClips().map(\.contentText)), ["keep", "gone"])
        XCTAssertEqual(try db.allClips().count, 2, "undo must not duplicate the clip whose delete failed")
    }

    /// A double delete (two requests for the same clip) must not record a second undo step.
    func testDeletingAnAlreadyDeletedClipRecordsNothing() async throws {
        let (store, _, clips) = try makeStore(with: ["only"])
        let buffer = ClipUndoBuffer()
        let first = await store.deleteRecordingUndo(clips, buffer: buffer)
        let second = await store.deleteRecordingUndo(clips, buffer: buffer)
        XCTAssertEqual(first.deletedCount, 1)
        XCTAssertEqual(second.deletedCount, 0)
        XCTAssertEqual(second.failedCount, 0)
        XCTAssertEqual(buffer.count, 1)
        XCTAssertNil(DeleteBannerPolicy.banner(deleted: 0, failed: 0, undoable: 0, tooLarge: 0, unreadable: 0))
    }

    /// Old code popped the step, then ran the restore asynchronously, and showed "Restored" without waiting:
    /// when the write failed the step was gone. Now the unrestored clips go back on the buffer.
    func testFailedUndoPutsTheBatchBack() async throws {
        let (store, db, clips) = try makeStore(with: ["undo me"])
        let buffer = ClipUndoBuffer()
        _ = await store.deleteRecordingUndo(clips, buffer: buffer)
        XCTAssertEqual(buffer.count, 1)
        try execute("CREATE TRIGGER block_insert BEFORE INSERT ON clips BEGIN SELECT RAISE(ABORT, 'forced'); END", on: db)

        let batch = try XCTUnwrap(buffer.popLast())
        let failed = await buffer.restoreBatch(batch, into: db)

        XCTAssertEqual(failed.restored, 0)
        XCTAssertEqual(failed.remaining, 1)
        XCTAssertEqual(buffer.count, 1, "the undo step survives a failed restore")
        let banner = UndoBannerPolicy.banner(restored: failed.restored, remaining: failed.remaining,
                                             categoryFailures: failed.categoryFailures)
        XCTAssertEqual(banner.level, .failure)
        XCTAssertTrue(banner.offersAction)
        XCTAssertFalse(banner.message.hasPrefix("Restored"))

        try execute("DROP TRIGGER block_insert", on: db)
        let retry = await buffer.restoreBatch(try XCTUnwrap(buffer.popLast()), into: db)
        XCTAssertEqual(retry.restored, 1)
        XCTAssertEqual(retry.remaining, 0)
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertEqual(try db.allClips().map(\.contentText), ["undo me"])
    }

    /// Old code counted every batch clip as restored; a failure midway restores the earlier clips only,
    /// and exactly the later ones stay on the buffer (no duplicates on the retry).
    func testPartialRestoreKeepsOnlyTheUnrestoredClips() async throws {
        let (store, db, clips) = try makeStore(with: ["first", "second"])
        let buffer = ClipUndoBuffer()
        _ = await store.deleteRecordingUndo(clips, buffer: buffer)
        let batch = try XCTUnwrap(buffer.popLast())
        XCTAssertEqual(batch.count, 2)
        // Fail the second clip of the batch only.
        let blocked = batch[1].clip.contentText
        try execute("""
            CREATE TRIGGER block_second BEFORE INSERT ON clips WHEN NEW.contentText = '\(blocked)'
            BEGIN SELECT RAISE(ABORT, 'forced'); END
            """, on: db)

        let outcome = await buffer.restoreBatch(batch, into: db)

        XCTAssertEqual(outcome.restored + outcome.remaining, 2)
        XCTAssertEqual(outcome.remaining, 1)
        XCTAssertEqual(buffer.steps.last?.count, 1)
        XCTAssertEqual(try db.allClips().count, 1)
    }

    func testBatchWithPartialSnapshotSaysHowManyCanBeUndone() {
        let banner = DeleteBannerPolicy.banner(deleted: 3, failed: 0, undoable: 1, tooLarge: 1, unreadable: 1)
        XCTAssertEqual(banner?.level, .warning)
        XCTAssertTrue(banner?.offersAction ?? false, "the one clip that can be undone still gets the Undo button")
        let message = banner?.message ?? ""
        XCTAssertTrue(message.contains("Undo restores only 1 of 3"), message)
        XCTAssertTrue(message.contains("1 too large to keep for Undo"), message)
        XCTAssertTrue(message.contains("1 couldn't be read for Undo"), message)

        let clean = DeleteBannerPolicy.banner(deleted: 2, failed: 0, undoable: 2, tooLarge: 0, unreadable: 0)
        XCTAssertEqual(clean?.message, "Deleted 2 clips")
        XCTAssertEqual(clean?.level, .info)
        XCTAssertTrue(clean?.offersAction ?? false)
    }

    // MARK: - Snapshot failure reasons (A12, fb8a A20)

    /// Old code returned nil for both "over the size cap" and "a read failed", so the alert always said "too large".
    func testSnapshotSeparatesTooLargeFromUnreadable() throws {
        let db = try makeTestDatabase(self)

        var broken = makeTextClip("broken")
        broken.mediaFilename = "broken.png"
        // A directory where the media file should be: it exists, reports no size, and cannot be read as data.
        try FileManager.default.createDirectory(at: db.media.url(for: "broken.png"), withIntermediateDirectories: true)
        XCTAssertEqual(failure(ClipUndoBuffer.snapshotResult(of: broken, categoryIDs: [], media: db.media)), .unreadable)

        var huge = makeTextClip("huge")
        huge.mediaFilename = "huge.png"
        let hugeURL = db.media.url(for: "huge.png")
        XCTAssertTrue(FileManager.default.createFile(atPath: hugeURL.path, contents: nil))
        let handle = try FileHandle(forWritingTo: hugeURL)
        try handle.truncate(atOffset: UInt64(ClipUndoBuffer.maxMediaBytes + 1024))
        try handle.close()
        XCTAssertEqual(failure(ClipUndoBuffer.snapshotResult(of: huge, categoryIDs: [], media: db.media)), .tooLarge)

        XCTAssertNotEqual(SnapshotFailure.tooLarge.alertMessage, SnapshotFailure.unreadable.alertMessage)
        XCTAssertFalse(SnapshotFailure.unreadable.alertMessage.contains("too large"))
        XCTAssertTrue(SnapshotFailure.tooLarge.alertMessage.contains("too large"))

        let fine = makeTextClip("fine")
        XCTAssertNotNil(ClipUndoBuffer.snapshot(of: fine, categoryIDs: [], media: db.media))
    }

    func testSnapshotsAreReadOffTheMainActor() async throws {
        let db = try makeTestDatabase(self)
        let requests = [SnapshotRequest(clip: makeTextClip("a"), categoryIDs: []),
                        SnapshotRequest(clip: makeTextClip("b"), categoryIDs: [])]
        let results = await ClipUndoBuffer.snapshotsOffMain(requests, media: db.media, database: db)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { if case .success = $0 { return true } else { return false } })
    }

    private func failure(_ result: Result<DeletedClipSnapshot, SnapshotFailure>) -> SnapshotFailure? {
        if case .failure(let reason) = result { return reason }
        return nil
    }

    // MARK: - Shortcut guards (fb8a A18, 43ed A22, A17)

    /// Old code: Cmd+R renamed the clip while the user typed in search, and Cmd+Return pasted from the field.
    func testCommandRenameAndReturnAreGuardedBySource() {
        XCTAssertFalse(SearchFieldShortcutPolicy.allowsRename(source: .search, query: "inv"))
        XCTAssertTrue(SearchFieldShortcutPolicy.allowsRename(source: .search, query: ""))
        XCTAssertTrue(SearchFieldShortcutPolicy.allowsRename(source: .list, query: "inv"))
        XCTAssertEqual(SearchFieldShortcutPolicy.commandReturn(source: .search), .ignore)
        XCTAssertEqual(SearchFieldShortcutPolicy.commandReturn(source: .list), .toggleSelection)
    }

    func testEditIsOfferedOnlyForNonSensitiveTextClips() {
        XCTAssertTrue(ClipEditPolicy.canEdit(kind: .text, isSensitive: false))
        XCTAssertFalse(ClipEditPolicy.canEdit(kind: .text, isSensitive: true))
        XCTAssertTrue(ClipEditPolicy.canEdit(kind: .image, isSensitive: false))
        XCTAssertFalse(ClipEditPolicy.canEdit(kind: .image, isSensitive: true))
        XCTAssertFalse(ClipEditPolicy.canEdit(kind: .file, isSensitive: false))
    }
}
