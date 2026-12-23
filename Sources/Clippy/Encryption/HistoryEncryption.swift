import ClippyCLICore
import Foundation
import os

/// Encryption of the saved history: whether it is on, the key while Clippy runs, and turning
/// it on and off.
///
/// Turning it on or off only records the wish and restarts Clippy. The conversion runs at
/// launch, before anything opens the database, so no write can slip in halfway. If it is
/// interrupted the next launch picks it up where it stopped (`HistoryConverter`).
///
/// What it protects: the files, wherever they are copied to, and against other programs
/// opening them. What it does not: an unlocked Mac with Clippy running, archives and iCloud
/// sync (readable on purpose, other Macs have to open them), and copies made before.
enum HistoryEncryption {
    /// What is written down beside the database. Holds no secret: the key is only here wrapped
    /// with the recovery code.
    struct State: Codable, Equatable, Sendable {
        enum Phase: String, Codable, Sendable { case off, turningOn, on, turningOff }
        var version = 1
        var phase: Phase
        var fingerprint: String
        var recovery: WrappedHistoryKey?
        /// True when encryption was turned off but some files could not be converted back yet.
        var leftovers: Bool?
        /// Why the last conversion did not happen or did not finish, for Settings to show.
        var lastProblem: String?
    }

    static let stateFileName = "history-encryption.json"

    // MARK: - The key while running

    private struct Active: Sendable {
        let key: HistoryKey
        let cipher: HistoryCipher
        let isSealing: Bool
    }
    private static let active = OSAllocatedUnfairLock<Active?>(initialState: nil)

    /// True while the history is encrypted.
    static var isActive: Bool { active.withLock { $0?.isSealing ?? false } }
    /// The key of an encrypted history; nil otherwise.
    static var key: HistoryKey? { active.withLock { $0.flatMap { $0.isSealing ? $0.key : nil } } }
    /// Seals what is written; nil while the history is not encrypted.
    static var sealer: HistoryCipher? { active.withLock { $0.flatMap { $0.isSealing ? $0.cipher : nil } } }
    /// Opens sealed files, also those left over after encryption was turned off.
    static var opener: HistoryCipher? { active.withLock { $0?.cipher } }

    /// `sealing` is false when the key only serves to read files left over from a turn-off.
    static func activate(_ key: HistoryKey?, sealing: Bool = true) {
        let value = key.map { Active(key: $0, cipher: HistoryCipher(key: $0), isSealing: sealing) }
        active.withLock { $0 = value }
    }

    // MARK: - Progress, for the window shown during a long conversion

    struct Progress: Equatable, Sendable {
        var isEncrypting: Bool
        /// 0...1
        var fraction: Double
    }
    private static let progressSlot = OSAllocatedUnfairLock<Progress?>(initialState: nil)
    static var progress: Progress? { progressSlot.withLock { $0 } }

    // MARK: - State file

    static var defaultSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clippy", isDirectory: true)
    }

    /// Files Clippy can always make again that hold something of the clips: link titles,
    /// embeddings and files handed over for a paste.
    static var contentCaches: [URL] {
        [LinkPreviewCache.defaultDirectory(), EmbeddingCache.defaultFileURL, PasteService.plainPasteDirectory]
    }

    /// Readable copies made for other apps that are normally gone when Clippy quits.
    static var strayCopies: [URL] {
        let temporary = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        return [ImageViewer.directory] + names.filter { $0.hasPrefix(QuickLookTempFiles.directoryPrefix) }
            .map { temporary.appendingPathComponent($0, isDirectory: true) }
    }

    static func stateURL(in support: URL) -> URL { support.appendingPathComponent(stateFileName) }

    /// Nil when encryption was never used here.
    static func loadState(in support: URL) throws -> State? {
        let url = stateURL(in: support)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url), let state = try? JSONDecoder().decode(State.self, from: data) else {
            throw HistoryEncryptionError.unreadableState
        }
        return state
    }

    static func save(_ state: State, in support: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = stateURL(in: support)
        try encoder.encode(state).write(to: url, options: .atomic)
        try DurableFile.sync(url)
    }

    // MARK: - Turning it on and off

    /// Stores the key and asks for the conversion at the next launch. Reuses a key already in
    /// the Keychain, so backups encrypted with it earlier stay readable.
    static func requestTurnOn(recoveryCode: RecoveryCode, in support: URL = defaultSupportDirectory,
                              keyStore: HistoryKeyStore = KeychainHistoryKeyStore()) throws {
        let old = try loadState(in: support)
        let key: HistoryKey
        if let existing = try keyStore.read() {
            if old?.leftovers == true, old?.fingerprint != existing.fingerprint { throw HistoryEncryptionError.wrongKey }
            key = existing
        } else if old?.leftovers == true {
            // Files are still sealed with that key; a new one would put them out of reach.
            throw HistoryEncryptionError.keyMissing
        } else {
            key = .random()
            try keyStore.save(key)
        }
        try save(State(phase: .turningOn, fingerprint: key.fingerprint, recovery: recoveryCode.wrap(key),
                       leftovers: old?.leftovers), in: support)
    }

    /// Asks for the conversion back to plain files at the next launch.
    static func requestTurnOff(in support: URL = defaultSupportDirectory) throws {
        guard var state = try loadState(in: support) else { return }
        state.phase = .turningOff
        state.lastProblem = nil
        try save(state, in: support)
    }

    /// Takes back a request that no launch has acted on yet (the user cancelled the restart).
    /// Going back to `turningOn` rather than `on` also finishes files an earlier run left over.
    static func cancelRequest(in support: URL = defaultSupportDirectory) {
        guard var state = try? loadState(in: support) else { return }
        switch state.phase {
        case .turningOn: state.phase = state.leftovers == true ? .turningOff : .off
        case .turningOff: state.phase = .turningOn
        case .off, .on: return
        }
        try? save(state, in: support)
    }

    /// Makes a new recovery code; the old one stops working.
    static func replaceRecoveryCode(with code: RecoveryCode, in support: URL = defaultSupportDirectory) throws {
        guard let key else { throw HistoryEncryptionError.keyMissing }
        var state = try loadState(in: support) ?? State(phase: .on, fingerprint: key.fingerprint)
        state.recovery = try code.wrap(key)
        try save(state, in: support)
        updateBackupKeyFiles(in: support)
    }

    // MARK: - Backups

    /// Puts what a recovery code needs beside an encrypted backup, so that a copy of the backup
    /// can be opened with the code when this Mac or its Keychain is gone. Holds no secret.
    static func writeKeyFile(toBackup folder: URL, in support: URL) {
        guard let state = try? loadState(in: support) else { return }
        do {
            try save(State(phase: .on, fingerprint: state.fingerprint, recovery: state.recovery), in: folder)
        } catch {
            ClippyLog.error("Could not write the key file of a backup: \(error)", category: ClippyLog.storage)
        }
    }

    /// Brings the key files of all backups in line with their databases.
    private static func updateBackupKeyFiles(in support: URL) {
        guard let state = try? loadState(in: support) else { return }
        for folder in HistoryConverter.backupFolders(in: support) {
            let database = folder.appendingPathComponent(ClipDatabase.snapshotDatabaseName)
            if !HistoryFormat.isEncryptedDatabase(atPath: database.path) {
                try? FileManager.default.removeItem(at: stateURL(in: folder))
            } else if ((try? loadState(in: folder))?.fingerprint ?? state.fingerprint) == state.fingerprint {
                writeKeyFile(toBackup: folder, in: support)
            }
        }
    }

    /// The key that opens `folder`'s backup: the one in use, the one in the Keychain, or the one
    /// its own key file gives for `code`.
    static func backupKey(for folder: URL, code: RecoveryCode?, keyStore: HistoryKeyStore) throws -> HistoryKey {
        let file = try? loadState(in: folder)
        if let code {
            guard let file, let wrapped = file.recovery else { throw HistoryEncryptionError.noRecoveryCode }
            return try code.unwrap(wrapped)
        }
        let known = [key, try? keyStore.read()].compactMap { $0 }
        guard let first = known.first else { throw HistoryEncryptionError.keyMissing }
        guard let file else { return first }
        guard let match = known.first(where: { $0.fingerprint == file.fingerprint }) else { throw HistoryEncryptionError.wrongKey }
        return match
    }

    /// Puts the key back in the Keychain from a recovery code.
    static func recover(with code: RecoveryCode, in support: URL = defaultSupportDirectory,
                        keyStore: HistoryKeyStore = KeychainHistoryKeyStore()) throws {
        guard let state = try loadState(in: support), let wrapped = state.recovery else {
            throw HistoryEncryptionError.noRecoveryCode
        }
        let key = try code.unwrap(wrapped)
        guard key.fingerprint == state.fingerprint else { throw HistoryEncryptionError.wrongRecoveryCode }
        try keyStore.save(key)
    }

    // MARK: - Launch

    /// Runs before the database opens: loads the key and finishes any conversion that was
    /// asked for or interrupted. Throws only when an encrypted history cannot be opened.
    /// `caches` hold readable traces of clips and are removed on a conversion. `strays` are
    /// readable copies a crash may have left behind, removed at every start while encrypted.
    static func prepare(support: URL = defaultSupportDirectory, caches: [URL] = [], strays: [URL] = [],
                        keyStore: HistoryKeyStore = KeychainHistoryKeyStore(),
                        converter: (HistoryKey) -> HistoryConverter? = { _ in nil }) throws {
        let databaseURL = support.appendingPathComponent(ClipDatabase.snapshotDatabaseName)
        let state = try loadState(in: support)
        let encrypted = HistoryFormat.isEncryptedDatabase(atPath: databaseURL.path)
        guard encrypted || (state.map { $0.phase != .off } ?? false) else {
            activate(nil)
            return
        }

        let key: HistoryKey
        do {
            guard let stored = try keyStore.read() else { throw HistoryEncryptionError.keyMissing }
            if let state, state.fingerprint != stored.fingerprint { throw HistoryEncryptionError.wrongKey }
            key = stored
        } catch {
            guard !encrypted, var current = state else { throw error }
            if current.phase == .turningOn {
                // Nothing is encrypted yet, so nothing is out of reach: carry on without encryption.
                giveUpTurningOn(current, key: nil, because: error, in: support)
                return
            }
            // Only a few files are still encrypted. They wait for the key; the history itself opens.
            guard current.phase == .turningOff, current.leftovers == true else { throw error }
            activate(nil)
            current.lastProblem = "Some files are still encrypted. \(error.localizedDescription)"
            try? save(current, in: support)
            return
        }
        activate(key)
        ProtectedFile.removeReadableCopies()
        strays.forEach { try? FileManager.default.removeItem(at: $0) }

        var current = state ?? State(phase: .off, fingerprint: key.fingerprint)
        // A database copied into place by hand can disagree with the setting. Encryption then stays
        // or becomes on, and a conversion brings everything into that one form.
        let wasOn = current.phase == .on
        if encrypted, current.phase == .off { current.phase = .turningOn }
        if wasOn, !encrypted, ClipDatabase.fileHasContent(databaseURL) { current.phase = .turningOn }
        // A readable copy of the database that a failed or interrupted conversion left behind.
        if wasOn, HistoryConverter.hasUnfinishedDatabase(in: support) { current.phase = .turningOn }
        guard current.phase == .turningOn || current.phase == .turningOff else {
            if current != state { try save(current, in: support) }
            return
        }

        caches.forEach { try? FileManager.default.removeItem(at: $0) }
        let turningOn = current.phase == .turningOn
        let conversion = converter(key) ?? HistoryConverter(support: support, key: key)
        progressSlot.withLock { $0 = Progress(isEncrypting: turningOn, fraction: 0) }
        defer { progressSlot.withLock { $0 = nil } }
        do {
            let report = try conversion.run(to: turningOn ? .encrypted : .plain) { fraction in
                progressSlot.withLock { slot in
                    slot = Progress(isEncrypting: turningOn, fraction: fraction)
                }
            }
            guard report.failedFiles == 0 else {
                // The database is done. These files still open in their old form, and the next
                // launch tries them again.
                let files = report.failedFiles == 1 ? "1 file" : "\(report.failedFiles) files"
                current.lastProblem = "\(files) could not be converted. Clippy tries again when it next starts."
                if !turningOn {
                    current.leftovers = true
                    activate(key, sealing: false)
                }
                try save(current, in: support)
                updateBackupKeyFiles(in: support)
                ClippyLog.error("History conversion left \(report.failedFiles) files unconverted", category: ClippyLog.storage)
                return
            }
            current.phase = turningOn ? .on : .off
            current.lastProblem = nil
            current.leftovers = nil
            try save(current, in: support)
            updateBackupKeyFiles(in: support)
            if !turningOn { activate(nil) }
            ClippyLog.info("History \(turningOn ? "encrypted" : "decrypted"): \(report.convertedFiles) files",
                           category: ClippyLog.storage)
        } catch {
            ClippyLog.error("History conversion stopped: \(error)", category: ClippyLog.storage)
            // The database is converted first and swapped in whole, so its form says where things stand.
            let nowEncrypted = HistoryFormat.isEncryptedDatabase(atPath: databaseURL.path)
            if turningOn, !nowEncrypted, wasOn {
                // Files are sealed already, so the key has to stay in use.
                current.phase = .on
                current.lastProblem = "The database is not encrypted yet. \(error.localizedDescription)"
                try save(current, in: support)
            } else if turningOn, !nowEncrypted {
                giveUpTurningOn(current, key: key, because: error, in: support)
            } else if !turningOn, nowEncrypted {
                current.phase = .on
                current.lastProblem = "Encryption was not turned off. \(error.localizedDescription)"
                try save(current, in: support)
            } else {
                current.lastProblem = error.localizedDescription
                if !turningOn {
                    current.leftovers = true
                    activate(key, sealing: false)
                }
                try save(current, in: support)
            }
        }
    }

    /// Goes on without encryption. Files left over from an earlier turn-off stay readable with
    /// `key`, and the next launch tries them again.
    private static func giveUpTurningOn(_ state: State, key: HistoryKey?, because error: Error, in support: URL) {
        var state = state
        let hasLeftovers = state.leftovers == true
        activate(hasLeftovers ? key : nil, sealing: false)
        state.phase = hasLeftovers ? .turningOff : .off
        state.lastProblem = "Encryption was not turned on. \(error.localizedDescription)"
        do { try save(state, in: support) } catch {
            ClippyLog.error("Could not save the encryption state: \(error)", category: ClippyLog.storage)
        }
    }
}

/// Flushes files to the disk itself, so a rename that follows survives a power cut.
enum DurableFile {
    static func sync(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { close(descriptor) }
        // F_FULLFSYNC also empties the drive's own cache; some volumes only support fsync.
        if fcntl(descriptor, F_FULLFSYNC) != 0, fsync(descriptor) != 0 {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
