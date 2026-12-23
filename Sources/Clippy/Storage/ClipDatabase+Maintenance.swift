import ClippyCLICore
import Foundation
import GRDB

// Backup/restore snapshots, VACUUM, integrity checking and orphaned-media
// reporting (DAT-15). UI-free: Settings can call these directly.

/// One on-disk backup: a folder holding `clippy.sqlite` and a `media/` copy.
struct BackupSnapshot: Equatable, Identifiable {
    var id: String { url.lastPathComponent }
    let url: URL
    let createdAt: Date
    /// Size of the database file inside the snapshot.
    let databaseBytes: Int64

    var databaseURL: URL { url.appendingPathComponent(ClipDatabase.snapshotDatabaseName) }
    var mediaURL: URL { url.appendingPathComponent("media", isDirectory: true) }
}

struct IntegrityReport: Equatable {
    /// True only when SQLite, foreign-key and FTS checks all came back clean.
    var isHealthy: Bool { problems.isEmpty }
    var problems: [String]
}

struct VacuumReport: Equatable {
    var bytesBefore: Int64
    var bytesAfter: Int64
    var reclaimed: Int64 { max(0, bytesBefore - bytesAfter) }
}

struct OrphanMediaReport: Equatable {
    /// Files in the media folder no clip references.
    var orphanedFiles: [String]
    var orphanedBytes: Int64
    /// Filenames a clip references that are missing on disk.
    var missingFiles: [String]
    /// Orphans actually deleted (0 for a report-only pass).
    var removedCount: Int
}

enum BackupError: Error, Equatable, LocalizedError {
    case snapshotUnhealthy([String])
    case snapshotMissing

    var errorDescription: String? {
        switch self {
        case .snapshotUnhealthy(let problems):
            return "The backup failed its integrity check and was not restored: \(problems.joined(separator: "; "))"
        case .snapshotMissing: return "The backup no longer exists on disk."
        }
    }
}

extension ClipDatabase {
    static let snapshotDatabaseName = "clippy.sqlite"

    /// Where snapshots live: `Backups/` next to the database file.
    var backupsDirectory: URL { Self.backupsDirectory(forDatabaseAt: databaseURL) }

    static func backupsDirectory(forDatabaseAt url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    }

    // MARK: - Integrity / vacuum

    /// `PRAGMA integrity_check`, `foreign_key_check` and the FTS index check.
    func integrityCheck() throws -> IntegrityReport {
        try Self.integrityProblems(in: dbQueue)
    }

    private static func integrityProblems(in reader: DatabaseReader) throws -> IntegrityReport {
        var problems: [String] = []
        try reader.read { db in
            let rows = try String.fetchAll(db, sql: "PRAGMA integrity_check")
            if rows != ["ok"] { problems += rows }
            let fk = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            for row in fk {
                let table: String = row[0]
                problems.append("foreign key violation in \(table)")
            }
        }
        // The FTS check writes nothing but must run on a writable statement.
        if let writer = reader as? DatabaseWriter {
            do {
                try writer.write { db in
                    try db.execute(sql: "INSERT INTO clips_fts(clips_fts) VALUES('integrity-check')")
                }
            } catch {
                problems.append("search index: \(error)")
            }
        }
        return IntegrityReport(problems: problems)
    }

    /// Rebuild the database file to reclaim free pages.
    func vacuum() throws -> VacuumReport {
        // WAL mode: VACUUM writes the rebuilt file into the WAL, so the file only
        // shrinks once that is checkpointed. Measure both ends after a truncating
        // checkpoint, otherwise "after" includes the fresh WAL and looks larger.
        checkpointWAL()
        let before = databaseFootprint()
        try dbQueue.vacuum()
        checkpointWAL()
        return VacuumReport(bytesBefore: before, bytesAfter: databaseFootprint())
    }

    /// Fold the WAL into the main file and truncate it. Best effort: the in-memory
    /// recovery sentinel has no WAL, and a concurrent reader can defer truncation.
    private func checkpointWAL() {
        try? dbQueue.writeWithoutTransaction { db -> Void in try db.checkpoint(.truncate) }
    }

    private func databaseFootprint() -> Int64 {
        ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let path = databaseURL.path + suffix
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
            return total + (size ?? 0)
        }
    }

    // MARK: - Backups

    /// Snapshot the database (consistent, via SQLite's online backup API) and a
    /// copy of the media folder into `Backups/clippy-<timestamp>/`.
    @discardableResult
    func createBackup(now: Date = Date()) throws -> BackupSnapshot {
        try Self.writeBackup(from: dbQueue, mediaDirectory: media.directory,
                             backupsDirectory: backupsDirectory, now: now,
                             key: isEncrypted ? HistoryEncryption.key : nil)
    }

    /// The snapshot writer, independent of any `ClipDatabase` instance so the
    /// upgrade path can run it before the connection pool exists.
    private static func writeBackup(from source: DatabaseReader, mediaDirectory: URL,
                                    backupsDirectory: URL, now: Date, key: HistoryKey?) throws -> BackupSnapshot {
        let fm = FileManager.default
        let stamp = Self.snapshotStamp(now)
        var folder = backupsDirectory.appendingPathComponent("clippy-\(stamp)", isDirectory: true)
        var attempt = 2
        while fm.fileExists(atPath: folder.path) {
            folder = backupsDirectory.appendingPathComponent("clippy-\(stamp)-\(attempt)", isDirectory: true)
            attempt += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            // Same key as the source: a backup of an encrypted history is encrypted too.
            let destination = try DatabaseQueue(path: folder.appendingPathComponent(Self.snapshotDatabaseName).path,
                                                configuration: makeConfiguration(key: key))
            try source.backup(to: destination)
            // The backup inherits WAL mode from the live database. A snapshot must
            // be one self-contained file: no -wal/-shm sidecars to lose in a copy,
            // and openable read-only.
            try destination.writeWithoutTransaction { db in
                _ = try String.fetchOne(db, sql: "PRAGMA journal_mode = DELETE")
            }
            try destination.close()
            // APFS clones these, so the copy is near-instant and shares blocks.
            try fm.copyItem(at: mediaDirectory, to: folder.appendingPathComponent("media", isDirectory: true))
            if key != nil {
                HistoryEncryption.writeKeyFile(toBackup: folder, in: backupsDirectory.deletingLastPathComponent())
            }
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        guard let snapshot = Self.readSnapshot(at: folder) else { throw BackupError.snapshotMissing }
        return snapshot
    }

    /// Existing snapshots, newest first.
    func listBackups() -> [BackupSnapshot] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap(Self.readSnapshot(at:)).sorted { $0.createdAt > $1.createdAt }
    }

    func deleteBackup(_ snapshot: BackupSnapshot) throws {
        try FileManager.default.removeItem(at: snapshot.url)
    }

    /// Replace the live database with a snapshot. The snapshot is integrity
    /// checked first (an unhealthy one is refused), and the current state is
    /// itself snapshotted so a restore is always reversible. Observers refresh.
    /// `recoveryCode` opens a backup that was encrypted with a key this Mac does not have.
    func restoreBackup(_ snapshot: BackupSnapshot, recoveryCode: RecoveryCode? = nil,
                       keyStore: HistoryKeyStore = KeychainHistoryKeyStore()) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: snapshot.databaseURL.path) else { throw BackupError.snapshotMissing }
        // Not read-only: a snapshot from an older build may still be in WAL mode,
        // and a read-only connection cannot create the sidecar files WAL needs.
        let liveKey = isEncrypted ? HistoryEncryption.key : nil
        guard !isEncrypted || liveKey != nil else { throw HistoryEncryptionError.keyMissing }
        let key = HistoryFormat.isEncryptedDatabase(atPath: snapshot.databaseURL.path)
            ? try HistoryEncryption.backupKey(for: snapshot.url, code: recoveryCode, keyStore: keyStore) : nil
        let (source, scratch) = try openSnapshot(snapshot, key: key, liveKey: liveKey)
        defer {
            try? source.close()
            if let scratch { try? fm.removeItem(at: scratch) }
        }
        let report = try Self.integrityProblems(in: source)
        guard report.isHealthy else { throw BackupError.snapshotUnhealthy(report.problems) }

        try createBackup()  // safety net taken before anything is overwritten
        // Before the copy, so no observation pulse during the restore reuses rows
        // cached from the old contents (ids and row versions repeat across files).
        bumpContentGeneration()
        try source.backup(to: dbQueue)
        // A snapshot from an older build may predate newer migrations.
        try Self.makeMigrator().migrate(dbQueue)
        if fm.fileExists(atPath: snapshot.mediaURL.path) {
            for name in (try? fm.contentsOfDirectory(atPath: snapshot.mediaURL.path)) ?? [] {
                let target = media.url(for: name)
                if !fm.fileExists(atPath: target.path) {
                    try restoreMedia(snapshot.mediaURL.appendingPathComponent(name), to: target, key: key, liveKey: liveKey)
                }
            }
        }
        cachedStarterCategoryID = nil
        try notifyExternalChanges()
    }

    /// The snapshot, encrypted like the live database or plain like it: SQLite can only copy
    /// between two of a kind. Any other snapshot is converted on a throwaway copy, never in
    /// place; the caller removes that copy's folder when it is done.
    private func openSnapshot(_ snapshot: BackupSnapshot, key: HistoryKey?, liveKey: HistoryKey?) throws
        -> (source: DatabaseQueue, scratch: URL?) {
        guard key != liveKey else {
            return (try DatabaseQueue(path: snapshot.databaseURL.path, configuration: Self.makeConfiguration(key: key)), nil)
        }
        // Among the readable copies, which Clippy also removes at its next start if this is cut short.
        let folder = ProtectedFile.readableDirectory.appendingPathComponent("restore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        do {
            let copy = folder.appendingPathComponent(Self.snapshotDatabaseName)
            try FileManager.default.copyItem(at: snapshot.databaseURL, to: copy)
            if let key { try HistoryConverter(support: folder, key: key).convertDatabase(at: copy, to: .plain) }
            if let liveKey { try HistoryConverter(support: folder, key: liveKey).convertDatabase(at: copy, to: .encrypted) }
            return (try DatabaseQueue(path: copy.path, configuration: Self.makeConfiguration(key: liveKey)), folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Copies one media file (or the sidecar folder) out of a snapshot in the live history's form.
    private func restoreMedia(_ source: URL, to target: URL, key: HistoryKey?, liveKey: HistoryKey?) throws {
        let fm = FileManager.default
        if (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                try restoreMedia(source.appendingPathComponent(name), to: target.appendingPathComponent(name),
                                 key: key, liveKey: liveKey)
            }
            return
        }
        let sealed = ProtectedFile.isSealed(source)
        if sealed ? key != nil && key == liveKey : liveKey == nil { return try fm.copyItem(at: source, to: target) }
        var data = try Data(contentsOf: source)
        if sealed {
            guard let key else { throw HistoryEncryptionError.keyMissing }
            data = try HistoryCipher(key: key).open(data)
        }
        if let liveKey { data = try HistoryCipher(key: liveKey).seal(data) }
        try data.write(to: target, options: .atomic)
    }

    private static func snapshotStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        return formatter.string(from: date)
    }

    private static func readSnapshot(at folder: URL) -> BackupSnapshot? {
        let db = folder.appendingPathComponent(snapshotDatabaseName)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: db.path),
              let created = attrs[.creationDate] as? Date ?? attrs[.modificationDate] as? Date else { return nil }
        return BackupSnapshot(url: folder, createdAt: created,
                              databaseBytes: (attrs[.size] as? NSNumber)?.int64Value ?? 0)
    }

    // MARK: - Upgrade safety

    static func fileHasContent(_ url: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        return (size?.int64Value ?? 0) > 0
    }

    /// Snapshots an existing database that still has migrations pending (some
    /// rebuild whole tables at launch). Runs BEFORE the connection pool exists, on
    /// a throwaway connection that is closed again: a pool reader opened ahead of
    /// the migrations keeps column positions cached from the old table layout and
    /// misdecodes rows after a rebuild. It never decodes clip rows. A failed
    /// snapshot is logged and the upgrade goes on: refusing to open would be worse
    /// than migrating without the safety net.
    static func backUpIfUpgradePending(databaseURL: URL, mediaDirectory: URL, key: HistoryKey?) {
        guard fileHasContent(databaseURL) else { return }
        do {
            let probe = try DatabaseQueue(path: databaseURL.path, configuration: makeConfiguration(key: key))
            defer { try? probe.close() }
            guard try probe.read({ try !makeMigrator().hasCompletedMigrations($0) }) else { return }
            let snapshot = try writeBackup(
                from: probe, mediaDirectory: mediaDirectory,
                backupsDirectory: backupsDirectory(forDatabaseAt: databaseURL), now: Date(), key: key)
            ClippyLog.info("Backed up database before upgrade: \(snapshot.url.lastPathComponent)",
                           category: ClippyLog.storage)
        } catch {
            ClippyLog.error("Pre-upgrade backup failed, migrating anyway: \(error)",
                            category: ClippyLog.storage)
        }
    }

    // MARK: - Orphaned media

    /// Compare the media folder with what clips reference. With `remove` false
    /// it only reports; with true it deletes the orphans (files younger than a
    /// minute are always spared: their row may still be in flight).
    @discardableResult
    func orphanMediaReport(remove: Bool = false) throws -> OrphanMediaReport {
        let referenced = try referencedMediaFilenames()
        let onDisk = Set(media.payloadFilenamesOnDisk())
        var orphans: [String] = []
        var bytes: Int64 = 0
        for name in onDisk.subtracting(referenced).sorted() {
            let url = media.url(for: name)
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            if let modified = values?.contentModificationDate, Date().timeIntervalSince(modified) < 60 { continue }
            orphans.append(name)
            bytes += Int64(values?.fileSize ?? 0)
        }
        if remove { media.delete(filenames: orphans) }
        return OrphanMediaReport(
            orphanedFiles: orphans, orphanedBytes: bytes,
            missingFiles: referenced.subtracting(onDisk).sorted(),
            removedCount: remove ? orphans.count : 0)
    }
}
