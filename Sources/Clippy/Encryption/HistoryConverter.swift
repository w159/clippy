import ClippyCLICore
import Darwin
import Foundation
import GRDB

/// Converts a whole history between plain and encrypted, in either direction.
///
/// Rules it keeps:
///  - The original stays where it is until a converted copy exists, matches it row for row
///    and is flushed to disk. Only then does one atomic rename put the copy in its place.
///  - Every step looks at what is on disk, never at a note of what was done. So it can stop
///    anywhere (crash, power cut, SIGKILL) and simply run again.
///  - The live database goes first. Whether it is encrypted tells how far the conversion got.
struct HistoryConverter {
    enum Form: Equatable, Sendable { case plain, encrypted }

    struct Report: Equatable {
        var convertedFiles = 0
        var failedFiles = 0
    }

    /// Points where a test stops the conversion to stand in for a crash.
    enum Step: Equatable, Sendable {
        case databaseExported, databaseVerified, originalKept, databaseSwapped, originalRemoved
        case fileConverted
    }

    let support: URL
    let key: HistoryKey
    var onStep: (Step) throws -> Void = { _ in }
    /// How long to wait for another program to let go of the database.
    var exclusiveAccessTimeout: TimeInterval = 10
    var availableSpace: (URL) -> Int64? = Self.freeSpace

    private var databaseURL: URL { support.appendingPathComponent(ClipDatabase.snapshotDatabaseName) }
    private var mediaURL: URL { support.appendingPathComponent("media", isDirectory: true) }
    private let fileManager = FileManager.default

    init(support: URL, key: HistoryKey) {
        self.support = support
        self.key = key
    }

    /// Single files beside the database that hold clip content.
    private var looseFiles: [URL] {
        ["assistant-conversation.json", "EditorDrafts.json"].map(support.appendingPathComponent(_:))
    }

    func run(to form: Form, progress: (Double) -> Void = { _ in }) throws -> Report {
        var report = Report()
        try convertDatabase(at: databaseURL, to: form)

        // A backup made with another key (on another Mac, say) is left as it is.
        let backups = Self.backupFolders(in: support).filter { folder in
            guard let file = try? HistoryEncryption.loadState(in: folder) else { return true }
            return file.fingerprint == key.fingerprint
        }
        for backup in backups {
            let snapshot = backup.appendingPathComponent(ClipDatabase.snapshotDatabaseName)
            guard fileManager.fileExists(atPath: snapshot.path) else { continue }
            do { try convertDatabase(at: snapshot, to: form) } catch {
                ClippyLog.error("Could not convert backup \(backup.lastPathComponent): \(error)", category: ClippyLog.storage)
                report.failedFiles += 1
            }
        }

        // The live folder first: its converted files can then be cloned into the backups.
        let folders = [mediaURL] + backups.map { $0.appendingPathComponent("media", isDirectory: true) }
        let files = folders.flatMap(contents(of:)) + looseFiles.filter { fileManager.fileExists(atPath: $0.path) }
        var converted: [String: URL] = [:]
        for (index, file) in files.enumerated() {
            do {
                if try convertFile(at: file, to: form, sameContent: converted[file.lastPathComponent]) {
                    report.convertedFiles += 1
                    try onStep(.fileConverted)
                }
                if Self.isNamedByContent(file.lastPathComponent) { converted[file.lastPathComponent] = file }
            } catch let error as HistoryEncryptionError {
                ClippyLog.error("Could not convert a stored file: \(error)", category: ClippyLog.storage)
                report.failedFiles += 1
            } catch let error as CocoaError {
                ClippyLog.error("Could not convert a stored file: \(error)", category: ClippyLog.storage)
                report.failedFiles += 1
            }
            progress(Double(index + 1) / Double(files.count))
        }
        return report
    }

    static func backupFolders(in support: URL) -> [URL] {
        let folder = ClipDatabase.backupsDirectory(forDatabaseAt: support.appendingPathComponent(ClipDatabase.snapshotDatabaseName))
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// True when a conversion stopped with a second copy of some database still on disk.
    static func hasUnfinishedDatabase(in support: URL) -> Bool {
        ([support] + backupFolders(in: support)).contains { folder in
            let database = folder.appendingPathComponent(ClipDatabase.snapshotDatabaseName)
            return ["converting", "original"].contains {
                FileManager.default.fileExists(atPath: database.appendingPathExtension($0).path)
            }
        }
    }

    // MARK: - Files

    private static let temporarySuffix = ".converting"

    /// Every file below `folder`, after clearing leftovers of an interrupted conversion.
    private func contents(of folder: URL) -> [URL] {
        guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var files: [URL] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if url.lastPathComponent.hasSuffix(Self.temporarySuffix) {
                try? fileManager.removeItem(at: url)
            } else {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Images, stored files and paste flavors are named after a hash of their content.
    static func isNamedByContent(_ name: String) -> Bool {
        let stem = name.hasPrefix("flavor-") ? name.dropFirst("flavor-".count) : Substring(name)
        let digits = stem.prefix(64)
        return digits.count == 64 && digits.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// Returns false when the file already had the wanted form.
    private func convertFile(at url: URL, to form: Form, sameContent: URL?) throws -> Bool {
        guard try ProtectedFile.checkSealed(url) != (form == .encrypted) else { return false }
        let modified = (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let temporary = url.appendingPathExtension("converting")
        try? fileManager.removeItem(at: temporary)
        // Gone already when all went well.
        defer { try? fileManager.removeItem(at: temporary) }
        let cipher = HistoryCipher(key: key)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if let sameContent, let other = try? cipher.open(Data(contentsOf: sameContent, options: .mappedIfSafe)),
           try cipher.open(data) == other {
            // An APFS clone: backups keep sharing their blocks with the live files. Compared first,
            // because a live file can be damaged or changed while the backup is still good.
            try fileManager.copyItem(at: sameContent, to: temporary)
        } else {
            let output = try form == .encrypted ? cipher.seal(data) : cipher.open(data)
            // Read back before the original goes: this is the only copy of the clip's bytes.
            try output.write(to: temporary)
            let written = try Data(contentsOf: temporary)
            guard try form == .encrypted ? cipher.open(written) == data : written == output else {
                throw HistoryEncryptionError.verificationFailed("a stored file")
            }
        }
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        attributes[.modificationDate] = modified
        try fileManager.setAttributes(attributes, ofItemAtPath: temporary.path)
        try DurableFile.sync(temporary)
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return true
    }

    // MARK: - Databases

    private func configuration(encrypted: Bool) -> Configuration {
        var config = ClipDatabase.makeConfiguration(key: encrypted ? key : nil)
        // The export copies tables in file order, so a child row can arrive before its parent.
        config.foreignKeysEnabled = false
        return config
    }

    private func originalURL(for url: URL) -> URL { url.appendingPathExtension("original") }

    func convertDatabase(at url: URL, to form: Form) throws {
        let temporary = url.appendingPathExtension("converting")
        removeDatabase(at: temporary)
        try settleInterruptedSwap(at: url)
        guard ClipDatabase.fileHasContent(url),
              HistoryFormat.isEncryptedDatabase(atPath: url.path) != (form == .encrypted) else { return }

        let size = ["", "-wal"].reduce(Int64(0)) { $0 + (ProtectedFile.diskSize(url.path + $1) ?? 0) }
        let needed = size + size / 4 + 20_000_000
        if let available = availableSpace(url), available < needed {
            throw HistoryEncryptionError.notEnoughSpace(needed: needed)
        }

        let source = try DatabaseQueue(path: url.path, configuration: configuration(encrypted: form == .plain))
        do {
            try takeExclusiveAccess(source, path: url.path)
            try export(source, to: temporary, form: form)
            // A backup's date is the creation date of its file.
            let dates = try fileManager.attributesOfItem(atPath: url.path)
                .filter { $0.key == .creationDate || $0.key == .modificationDate }
            try fileManager.setAttributes(dates, ofItemAtPath: temporary.path)
            try DurableFile.sync(temporary)
            try onStep(.databaseVerified)
            // `source` still holds the exclusive lock here, so the file cannot change under the swap.
            try swap(temporary, into: url)
        } catch {
            try? source.close()
            // When turning off it is readable, and nothing would come back for it.
            removeDatabase(at: temporary)
            throw error
        }
        try source.close()
        try settleInterruptedSwap(at: url)
        try onStep(.originalRemoved)
    }

    /// Leaves WAL mode, which SQLite only allows when no other connection exists. That proves
    /// nobody else has the file open: a second process would keep writing to the old file after
    /// the swap, and would delete the new file's WAL when it closes.
    private func takeExclusiveAccess(_ source: DatabaseQueue, path: String) throws {
        let deadline = Date().addingTimeInterval(exclusiveAccessTimeout)
        while true {
            do {
                try source.writeWithoutTransaction { db in
                    let mode = try String.fetchOne(db, sql: "PRAGMA journal_mode = DELETE")
                    guard mode == "delete" else { throw DatabaseError(resultCode: .SQLITE_BUSY) }
                    // In exclusive mode this lock is kept until the connection closes.
                    try db.execute(sql: "PRAGMA locking_mode = EXCLUSIVE")
                    try db.execute(sql: "BEGIN EXCLUSIVE; COMMIT")
                }
                return
            } catch let error as DatabaseError where error.resultCode == .SQLITE_BUSY || error.resultCode == .SQLITE_LOCKED {
                // SQLite does not wait here by itself, whatever the busy timeout says.
                guard Date() < deadline else { throw HistoryEncryptionError.inUse(by: Self.programsUsing(path)) }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
    }

    private func export(_ source: DatabaseQueue, to temporary: URL, form: Form) throws {
        try source.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS converted KEY ?",
                           arguments: [temporary.path, form == .encrypted ? key.databasePassphrase : ""])
            var detached = false
            defer { if !detached { try? db.execute(sql: "DETACH DATABASE converted") } }
            // Not IMMEDIATE: that starts a write in both files, and SQLite then keeps a
            // "super-journal" beside the original, which a crash would leave behind. The original
            // is only read, and the exclusive lock is held already.
            try db.execute(sql: "BEGIN")
            do {
                _ = try Row.fetchOne(db, sql: "SELECT sqlcipher_export('converted')")
                let version = try Int64.fetchOne(db, sql: "PRAGMA main.user_version") ?? 0
                try db.execute(sql: "PRAGMA converted.user_version = \(version)")
                try onStep(.databaseExported)
                try Self.verify(db)
                try db.execute(sql: "COMMIT")
            } catch {
                try? db.execute(sql: "ROLLBACK")
                throw error
            }
            try db.execute(sql: "DETACH DATABASE converted")
            detached = true
        }
    }

    /// Compares `converted` with `main`: schema, row counts, every value of every table
    /// (the search index's own tables included), and SQLite's integrity check.
    static func verify(_ db: Database) throws {
        let schema = "SELECT type, name, tbl_name, sql FROM"
        for (one, other) in [("main", "converted"), ("converted", "main")] {
            let differs = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(\(schema) \(one).sqlite_master EXCEPT \(schema) \(other).sqlite_master)
                """) ?? true
            if differs { throw HistoryEncryptionError.verificationFailed("schema") }
        }
        let tables = try Row.fetchAll(db, sql: """
            SELECT name, sql FROM main.sqlite_master WHERE type = 'table' ORDER BY name
            """)
        for table in tables {
            let name: String = table["name"]
            // A virtual table's content lives in its shadow tables, which are in this list too.
            if (table["sql"] as String?)?.uppercased().hasPrefix("CREATE VIRTUAL") == true { continue }
            let quoted = name.quotedDatabaseIdentifier
            let columns = try Row.fetchAll(db, sql: "PRAGMA main.table_info(\(quoted))")
            let differs = try Bool.fetchOne(db, sql: Self.differenceSQL(table: quoted, columns: columns)) ?? true
            let count = "SELECT COUNT(*) FROM"
            let sameCount = try Bool.fetchOne(
                db, sql: "SELECT (\(count) main.\(quoted)) = (\(count) converted.\(quoted))") ?? false
            guard !differs, sameCount else { throw HistoryEncryptionError.verificationFailed("table \(name)") }
        }
        let integrity = try String.fetchAll(db, sql: "PRAGMA converted.integrity_check")
        guard integrity == ["ok"] else { throw HistoryEncryptionError.verificationFailed(integrity.prefix(3).joined(separator: "; ")) }
    }

    /// True when any row of `main.table` has no identical row in `converted.table`.
    private static func differenceSQL(table: String, columns: [Row]) -> String {
        let keys = columns.filter { ($0["pk"] as Int) > 0 }
        guard keys.count == 1, (keys[0]["type"] as String).uppercased() == "INTEGER" else {
            // Small tables only (memberships, search bookkeeping): EXCEPT holds one side in memory.
            return "SELECT EXISTS(SELECT * FROM main.\(table) EXCEPT SELECT * FROM converted.\(table))"
        }
        // By primary key, one row at a time, so a history of any size is compared in place.
        let id = (keys[0]["name"] as String).quotedDatabaseIdentifier
        let unequal = columns.map { column -> String in
            let name = (column["name"] as String).quotedDatabaseIdentifier
            return "a.\(name) IS NOT b.\(name)"
        }.joined(separator: " OR ")
        return """
            SELECT EXISTS(SELECT 1 FROM main.\(table) a LEFT JOIN converted.\(table) b ON b.\(id) = a.\(id)
            WHERE b.\(id) IS NULL OR \(unequal))
            """
    }

    /// Puts `temporary` in place of `url`, keeping the original beside it until the new file
    /// has been opened (`settleInterruptedSwap`).
    private func swap(_ temporary: URL, into url: URL) throws {
        let original = originalURL(for: url)
        try? fileManager.removeItem(at: original)
        try fileManager.linkItem(at: url, to: original)
        try onStep(.originalKept)
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        try? DurableFile.sync(url.deletingLastPathComponent())
        try onStep(.databaseSwapped)
    }

    /// Deals with an original left beside the database: removes it once the database in place
    /// opens and is sound, puts it back otherwise.
    private func settleInterruptedSwap(at url: URL) throws {
        let original = originalURL(for: url)
        guard fileManager.fileExists(atPath: original.path) else { return }
        if (try? isSound(url)) == true {
            removeDatabase(at: original)
        } else {
            ClippyLog.error("The converted database did not open; restoring the original", category: ClippyLog.storage)
            for suffix in ["-wal", "-shm", "-journal"] { try? fileManager.removeItem(atPath: url.path + suffix) }
            guard rename(original.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            throw HistoryEncryptionError.verificationFailed("the converted database did not open")
        }
    }

    private func isSound(_ url: URL) throws -> Bool {
        guard ClipDatabase.fileHasContent(url) else { return false }
        let encrypted = HistoryFormat.isEncryptedDatabase(atPath: url.path)
        let queue = try DatabaseQueue(path: url.path, configuration: configuration(encrypted: encrypted))
        defer { try? queue.close() }
        return try queue.read { try String.fetchAll($0, sql: "PRAGMA quick_check") } == ["ok"]
    }

    private func removeDatabase(at url: URL) {
        for suffix in ["", "-wal", "-shm", "-journal"] { try? fileManager.removeItem(atPath: url.path + suffix) }
    }

    private static func freeSpace(at url: URL) -> Int64? {
        // Not the "important usage" figure: it counts space macOS might free later.
        (try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey]))?
            .volumeAvailableCapacity.map { Int64($0) }
    }

    /// Names of other running programs that have `path` open.
    static func programsUsing(_ path: String) -> [String] {
        let size = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, path, 0, nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 16)
        let used = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, path, 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard used > 0 else { return [] }
        var names: [String] = []
        for pid in pids.prefix(Int(used) / MemoryLayout<pid_t>.stride) where pid > 0 && pid != getpid() {
            var buffer = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if !names.contains(name) { names.append(name) }
        }
        return names
    }
}
