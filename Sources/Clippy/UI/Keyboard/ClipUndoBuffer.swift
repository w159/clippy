import Foundation
import AppKit

/// A deleted clip captured before deletion so it can be restored (KEY-11).
struct DeletedClipSnapshot: Sendable {
    /// The full row, including its original id, dates and titles.
    let clip: Clip
    /// Category memberships at deletion time.
    let categoryIDs: Set<Int64>
    /// Bytes of the media files the delete removes from disk, by filename.
    let media: [String: Data]
}

/// Why a clip could not be snapshotted for Undo. Kept apart because the user needs
/// different words: "too large" is a limit, "unreadable" is an error (a read failed).
enum SnapshotFailure: Error, Equatable, Sendable {
    case tooLarge
    case unreadable

    /// Body of the "delete anyway?" alert for a clip that cannot be undone.
    var alertMessage: String {
        switch self {
        case .tooLarge:
            return "This clip is too large to keep for Undo, so deleting it cannot be undone."
        case .unreadable:
            return "Clippy couldn't read this clip to keep a copy for Undo, so deleting it cannot be undone."
        }
    }
}

/// A clip to snapshot plus its memberships, read on the main actor and handed to a background read.
struct SnapshotRequest: Sendable {
    let clip: Clip
    let categoryIDs: Set<Int64>
}

/// What an undo attempt did. `remaining` clips could not be restored and were put back on the buffer.
struct UndoRestoreReport: Sendable {
    var restored = 0
    var categoryFailures = 0
    var remaining: [DeletedClipSnapshot] = []
    var error: (any Error)?
}

/// Result of `ClipUndoBuffer.restoreBatch`, for the status banner.
struct UndoOutcome: Equatable, Sendable {
    let restored: Int
    let remaining: Int
    let categoryFailures: Int
}

/// In-memory, capped undo stack for deletes. Each entry is one delete action
/// (a single clip or a whole batch). Never persisted: it holds clip content, so
/// it is cleared when the app quits. Main-thread use.
@MainActor
final class ClipUndoBuffer {
    /// Shared buffer used by the panel.
    static let shared = ClipUndoBuffer(observesTermination: true)

    /// Largest media payload snapshotted per clip; bigger clips are deleted
    /// without an undo entry rather than held in memory.
    nonisolated static let maxMediaBytes = 32 * 1024 * 1024

    private(set) var steps: [[DeletedClipSnapshot]] = []
    let capacity: Int
    private var terminationObserver: NSObjectProtocol?

    init(capacity: Int = 20, observesTermination: Bool = false) {
        self.capacity = max(1, capacity)
        if observesTermination {
            terminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.clear() } }
        }
    }

    isolated deinit { terminationObserver.map(NotificationCenter.default.removeObserver) }

    var isEmpty: Bool { steps.isEmpty }
    var count: Int { steps.count }

    /// Captures `clip` (with its category memberships and media bytes) before the
    /// caller deletes it. Failure says whether the media is over `maxMediaBytes` or a read failed.
    /// With `database`, a light clip (no RTF/HTML) is resolved to a full one first, because
    /// restoring re-inserts this exact row and the blobs cannot be read back after the delete.
    /// `nonisolated`: it only reads the database and disk, so it can run off the main actor.
    nonisolated static func snapshotResult(
        of listClip: Clip, categoryIDs: Set<Int64>, media: MediaStore, database: ClipDatabase? = nil
    ) -> Result<DeletedClipSnapshot, SnapshotFailure> {
        var clip = listClip
        if let database {
            do { clip = try database.withRichContent(listClip) } catch {
                ClippyLog.error("undo snapshot: reading the clip failed: \(error)", category: ClippyLog.storage)
                return .failure(.unreadable)
            }
        }
        var files: [String: Data] = [:]
        var total = 0
        for name in clip.mediaFilenames where !name.isEmpty {
            let url = media.url(for: name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += size
            // Size first: a clip over the cap is never read into memory.
            guard total <= maxMediaBytes else { return .failure(.tooLarge) }
            guard let data = try? Data(contentsOf: url) else {
                ClippyLog.error("undo snapshot: reading a media file failed", category: ClippyLog.storage)
                return .failure(.unreadable)
            }
            files[name] = data
        }
        return .success(DeletedClipSnapshot(clip: clip, categoryIDs: categoryIDs, media: files))
    }

    /// `snapshotResult` without the reason; nil when the clip cannot be kept for Undo.
    nonisolated static func snapshot(of listClip: Clip, categoryIDs: Set<Int64>, media: MediaStore,
                                     database: ClipDatabase? = nil) -> DeletedClipSnapshot? {
        if case .success(let snapshot) = snapshotResult(of: listClip, categoryIDs: categoryIDs, media: media,
                                                       database: database) {
            return snapshot
        }
        return nil
    }

    /// Snapshots `requests` on a background thread (reads up to 32 MB per clip), results in request order.
    /// The main actor only waits, so the panel stays responsive while a large image is read.
    nonisolated static func snapshotsOffMain(
        _ requests: [SnapshotRequest], media: MediaStore, database: ClipDatabase
    ) async -> [Result<DeletedClipSnapshot, SnapshotFailure>] {
        await Task.detached(priority: .userInitiated) {
            requests.map {
                ClipUndoBuffer.snapshotResult(of: $0.clip, categoryIDs: $0.categoryIDs, media: media, database: database)
            }
        }.value
    }

    /// Records one delete action. Oldest entries fall off past `capacity`.
    func record(_ snapshots: [DeletedClipSnapshot]) {
        guard !snapshots.isEmpty else { return }
        steps.append(snapshots)
        if steps.count > capacity { steps.removeFirst(steps.count - capacity) }
    }

    /// Records only the snapshots of clips that were really deleted, so a failed delete
    /// never leaves an entry that undo would turn into a duplicate. Returns what was recorded.
    @discardableResult
    func recordDeleted(_ snapshots: [DeletedClipSnapshot], deletedIDs: Set<Int64>) -> [DeletedClipSnapshot] {
        let kept = snapshots.filter { $0.clip.id.map(deletedIDs.contains) ?? false }
        record(kept)
        return kept
    }

    /// Removes and returns the most recent delete action.
    func popLast() -> [DeletedClipSnapshot]? { steps.popLast() }

    func clear() { steps.removeAll() }

    /// Restores a batch popped with `popLast` on a background thread. Clips that could
    /// not be restored go back on the buffer, so a failed undo keeps its step.
    func restoreBatch(_ batch: [DeletedClipSnapshot], into database: ClipDatabase) async -> UndoOutcome {
        let report = await Task.detached(priority: .userInitiated) {
            ClipUndoBuffer.restoreReport(batch, into: database)
        }.value
        if !report.remaining.isEmpty { record(report.remaining) }
        return UndoOutcome(restored: report.restored, remaining: report.remaining.count,
                           categoryFailures: report.categoryFailures)
    }

    /// Re-inserts the snapshotted clips through the database's public APIs:
    /// media files first, then the row (a fresh id when the old one was reused),
    /// then category memberships (a category deleted meanwhile is skipped).
    /// Returns the number of clips restored. `onCategoryFailures` is called once,
    /// after all clips are restored, with the count of memberships that could not be re-applied.
    /// `nonisolated`: it touches no buffer state, only the database and disk, and
    /// runs on the store's serial write queue (never the main thread).
    @discardableResult
    nonisolated static func restore(
        _ snapshots: [DeletedClipSnapshot], into database: ClipDatabase,
        onCategoryFailures: (@Sendable (Int) -> Void)? = nil
    ) throws -> Int {
        let report = restoreReport(snapshots, into: database)
        if let error = report.error { throw error }
        if report.categoryFailures > 0 { onCategoryFailures?(report.categoryFailures) }
        return report.restored
    }

    /// Like `restore` but reports instead of throwing: stops at the first clip that fails and
    /// lists it and everything after it in `remaining`, so the caller can keep exactly those for a retry.
    nonisolated static func restoreReport(_ snapshots: [DeletedClipSnapshot], into database: ClipDatabase)
        -> UndoRestoreReport
    {
        var report = UndoRestoreReport()
        for (offset, snap) in snapshots.enumerated() {
            do {
                let result = try restoreOne(snap, into: database)
                if result.restored { report.restored += 1 }
                report.categoryFailures += result.categoryFailures
            } catch {
                ClippyLog.error("undo delete: restore failed: \(error)", category: ClippyLog.storage)
                report.remaining = Array(snapshots[offset...])
                report.error = error
                break
            }
        }
        return report
    }

    private nonisolated static func restoreOne(
        _ snap: DeletedClipSnapshot, into database: ClipDatabase
    ) throws -> (restored: Bool, categoryFailures: Int) {
        for (name, data) in snap.media {
            let url = database.media.url(for: name)
            if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        }
        var clip = snap.clip
        if let id = clip.id, try database.clipExists(id: id) { clip.id = nil }
        try database.dbQueue.write { connection in try clip.insert(connection) }
        guard let newID = clip.id else { return (false, 0) }
        var categoryFailures = 0
        for categoryID in snap.categoryIDs {
            do { try database.setClip(newID, inCategory: categoryID, true) } catch {
                categoryFailures += 1
                ClippyLog.error("undo delete: category restore failed: \(error)", category: ClippyLog.storage)
            }
        }
        return (true, categoryFailures)
    }
}
