import Foundation
import GRDB

extension ClipDatabase {
    /// Clips strictly older than the (createdAt, id) cursor, newest first. Keyset
    /// paging so a huge history costs the same per page.
    func olderClips(beforeCreatedAt createdAt: Date, id: Int64, limit: Int) throws -> [Clip] {
        guard limit > 0 else { return [] }
        return try dbQueue.read { connection in
            try Clip.fetchAll(
                connection,
                sql: """
                    SELECT * FROM clips
                    WHERE createdAt < ? OR (createdAt = ? AND id < ?)
                    ORDER BY createdAt DESC, id DESC LIMIT ?
                    """,
                arguments: [createdAt, createdAt, id, limit])
        }
    }

    /// Which of `ids` still exist.
    func existingClipIDs(among ids: [Int64]) throws -> Set<Int64> {
        guard !ids.isEmpty else { return [] }
        return try dbQueue.read { connection in
            let marks = ids.map { _ in "?" }.joined(separator: ", ")
            return Set(try Int64.fetchAll(connection, sql: "SELECT id FROM clips WHERE id IN (\(marks))",
                                          arguments: StatementArguments(ids)))
        }
    }
}

/// Paging bookkeeping for `ClipStore`'s older history. A class in a side table because an
/// extension cannot add stored properties and ClipStore.swift is not part of this change.
@MainActor
final class OlderPagingState {
    /// Bumped by `resetOlder`; a load that finishes under an older generation drops its page.
    var generation = 0
    /// True while a page read is running: a second request must not start a duplicate read.
    var inFlight = false
    /// True while the list foot is on screen: a finished page chains the next one until it is pushed off.
    var footerVisible = false
}

/// What `ClipStore.deleteRecordingUndo` did, for the status banner.
struct ClipDeletionOutcome: Equatable, Sendable {
    /// Clips whose delete succeeded.
    var deletedCount = 0
    /// Clips whose delete failed (they are still in the database).
    var failedCount = 0
    /// Deleted clips that now have an undo entry.
    var undoableCount = 0
    /// Deleted clips without one because their media is over the cap.
    var tooLargeCount = 0
    /// Deleted clips without one because a read failed.
    var unreadableCount = 0
}

/// Per-id result of the background delete.
struct DeleteRowsReport: Sendable {
    var deleted: [Int64] = []
    var failed = 0
}

extension ClipStore {
    private static let pagingStates = NSMapTable<ClipStore, OlderPagingState>.weakToStrongObjects()

    /// Paging state for this store (created on first use, released with the store).
    var olderPaging: OlderPagingState {
        if let state = Self.pagingStates.object(forKey: self) { return state }
        let state = OlderPagingState()
        Self.pagingStates.setObject(state, forKey: self)
        return state
    }

    /// True when no search is active (the History list shows plain history).
    var isBrowsingHistory: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// True while a page read is running.
    var isLoadingOlder: Bool { olderPaging.inFlight }

    /// Whether the UI may start another page now: browse mode, a full resident window (else there is
    /// nothing older), more history left, no failure waiting for Retry and no read in flight.
    var canLoadOlder: Bool {
        isBrowsingHistory && hasMoreOlder && olderLoadError == nil && !olderPaging.inFlight
            && recents.count >= displayLimit
    }

    /// `recents` plus any older clips already paged in (browse mode list).
    func residentClips() -> [Clip] {
        guard !olderClips.isEmpty else { return recents }
        let known = Set(recents.compactMap(\.id))
        return recents + olderClips.filter { $0.id.map { !known.contains($0) } ?? false }
    }

    /// Starts loading the next page of older history when the UI reached the end of the list
    /// (cursor on the last row, or the list foot on screen). Nil, doing nothing, outside browse mode,
    /// while a page is in flight, after a failure (Retry clears it) and once the oldest clip is shown.
    @discardableResult
    func requestOlderPage() -> Task<Void, Never>? {
        guard canLoadOlder else { return nil }
        return Task { await loadOlder() }
    }

    /// Retry after `olderLoadError`: clears it and loads the next page.
    func retryOlder() {
        olderLoadError = nil
        Task { await loadOlder() }
    }

    /// The list foot came on (or went off) screen. While it is visible, pages keep loading until it is pushed off.
    func setOlderFooterVisible(_ visible: Bool) {
        olderPaging.footerVisible = visible
        if visible { requestOlderPage() }
    }

    /// Loads up to `limit` clips older than `clip` (default: the oldest clip
    /// currently shown), appends them to `olderClips` and returns them. Reaches
    /// history beyond the 300-item resident window. Sets `hasMoreOlder`.
    /// A call while another load runs returns nothing; a load that finishes after `resetOlder`
    /// (the panel hid meanwhile) drops its page instead of repopulating the released list.
    @discardableResult
    func loadOlder(before clip: Clip? = nil, limit: Int = 100) async -> [Clip] {
        let paging = olderPaging
        guard !paging.inFlight else { return [] }
        guard let cursor = clip ?? residentClips().min(by: { ($0.createdAt, $0.id ?? 0) < ($1.createdAt, $1.id ?? 0) }),
              let cursorID = cursor.id else { return [] }
        let createdAt = cursor.createdAt
        let generation = paging.generation
        paging.inFlight = true
        let database = self.database
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<[Clip], any Error> in
            Result { try database.olderClips(beforeCreatedAt: createdAt, id: cursorID, limit: limit) }
        }.value
        // A reset while the read ran: the new generation owns the state, this page is stale.
        guard paging.generation == generation else { return [] }
        paging.inFlight = false
        let page: [Clip]
        switch outcome {
        case .success(let loaded):
            page = loaded
        case .failure(let error):
            ClippyLog.error("Loading older clips failed: \(error)", category: ClippyLog.storage)
            olderLoadError = "Couldn't load older clips."
            return []
        }
        // Every write below is guarded: a page that adds nothing (the oldest clip was already shown) must not
        // invalidate the views that read these, nor re-assign `clips` (which bumps `categoryPaneVersion`).
        if olderLoadError != nil { olderLoadError = nil }
        let known = Set(olderClips.compactMap(\.id))
        let fresh = page.filter { $0.id.map { !known.contains($0) } ?? false }
        if !fresh.isEmpty { olderClips += fresh }
        let more = page.count == limit
        if hasMoreOlder != more { hasMoreOlder = more }
        if isBrowsingHistory, !fresh.isEmpty { clips = residentClips() }
        if paging.footerVisible { requestOlderPage() }
        return page
    }

    /// Forgets paged-in history (the panel calls this when it hides, to release memory) and
    /// invalidates any page read still running.
    func resetOlder() {
        let paging = olderPaging
        paging.generation &+= 1
        paging.inFlight = false
        paging.footerVisible = false
        hasMoreOlder = true
        olderLoadError = nil
        guard !olderClips.isEmpty else { return }
        olderClips = []
        if isBrowsingHistory { clips = recents }
    }

    /// Drops paged-in clips deleted or evicted since they were loaded.
    func pruneOlder() {
        let ids = olderClips.compactMap(\.id)
        guard !ids.isEmpty else { return }
        let database = self.database
        Task.detached(priority: .utility) { [weak self] in
            guard let alive = try? database.existingClipIDs(among: ids) else { return }
            await MainActor.run { [weak self] in
                guard let self, alive.count != ids.count else { return }
                self.olderClips.removeAll { $0.id.map { !alive.contains($0) } ?? true }
                if self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.clips = self.residentClips()
                }
            }
        }
    }

    // MARK: - Delete with undo

    /// Snapshots `clips` for Undo (off the main actor, unless `prepared` already holds them), deletes
    /// them, and records an undo entry only for the clips whose delete succeeded. A failed delete
    /// therefore leaves no entry that undo would turn into a duplicate of a clip that never went away.
    func deleteRecordingUndo(_ clips: [Clip], prepared: [DeletedClipSnapshot]? = nil,
                             buffer: ClipUndoBuffer) async -> ClipDeletionOutcome {
        let database = self.database
        let ids = clips.compactMap(\.id)
        var snapshots: [DeletedClipSnapshot] = []
        var failures: [Int64: SnapshotFailure] = [:]
        if let prepared {
            snapshots = prepared
        } else {
            let requests = clips.filter { $0.id != nil }.map {
                SnapshotRequest(clip: $0, categoryIDs: categoryIDs(for: $0))
            }
            let results = await ClipUndoBuffer.snapshotsOffMain(requests, media: database.media, database: database)
            for (request, result) in zip(requests, results) {
                switch result {
                case .success(let snapshot): snapshots.append(snapshot)
                case .failure(let reason): if let id = request.clip.id { failures[id] = reason }
                }
            }
        }
        let report = await Task.detached(priority: .userInitiated) {
            ClipStore.deleteRows(ids, from: database)
        }.value
        let deleted = Set(report.deleted)
        if !deleted.isEmpty {
            // Drop them from the paged-in list now; recents follow with the database pulse.
            olderClips.removeAll { $0.id.map(deleted.contains) ?? false }
            if self.clips.contains(where: { $0.id.map(deleted.contains) ?? false }) {
                self.clips.removeAll { $0.id.map(deleted.contains) ?? false }
            }
        }
        let kept = buffer.recordDeleted(snapshots, deletedIDs: deleted)
        var outcome = ClipDeletionOutcome(deletedCount: report.deleted.count, failedCount: report.failed,
                                          undoableCount: kept.count)
        for id in report.deleted {
            switch failures[id] {
            case .tooLarge?: outcome.tooLargeCount += 1
            case .unreadable?: outcome.unreadableCount += 1
            case nil: break
            }
        }
        return outcome
    }

    /// Deletes the clips that still exist, one by one so one failure does not hide the others.
    /// A clip already gone (a double delete) is neither deleted nor failed.
    nonisolated static func deleteRows(_ ids: [Int64], from database: ClipDatabase) -> DeleteRowsReport {
        var report = DeleteRowsReport()
        let present: Set<Int64>
        do { present = try database.existingClipIDs(among: ids) } catch {
            ClippyLog.error("deleteClips: lookup failed: \(error)", category: ClippyLog.storage)
            report.failed = ids.count
            return report
        }
        for id in ids where present.contains(id) {
            do {
                try database.deleteClip(id: id)
                ClipSpotlightIndexer.remove(clipID: id)
                report.deleted.append(id)
            } catch {
                ClippyLog.error("deleteClip failed: \(error)", category: ClippyLog.storage)
                report.failed += 1
            }
        }
        return report
    }
}
