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
        /// Why the last conversion did not happen or did not finish, for Settings to show.
        var lastProblem: String?
    }

    static let stateFileName = "history-encryption.json"

    // MARK: - The key while running

    private struct Active: Sendable {
        let key: HistoryKey
        let cipher: HistoryCipher
    }
    private static let active = OSAllocatedUnfairLock<Active?>(initialState: nil)

    /// Seals and opens files; nil while the history is not encrypted.
    static var cipher: HistoryCipher? { active.withLock { $0?.cipher } }
    static var key: HistoryKey? { active.withLock { $0?.key } }
    static var isActive: Bool { active.withLock { $0 != nil } }

    static func activate(_ key: HistoryKey?) {
        let value = key.map { Active(key: $0, cipher: HistoryCipher(key: $0)) }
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
        let key: HistoryKey
        if let existing = try keyStore.read() {
            key = existing
        } else {
            key = .random()
            try keyStore.save(key)
        }
        try save(State(phase: .turningOn, fingerprint: key.fingerprint, recovery: recoveryCode.wrap(key)), in: support)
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
        case .turningOn: state.phase = .off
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
    /// `caches` are removed on a conversion: they hold readable traces of clips.
    static func prepare(support: URL = defaultSupportDirectory, caches: [URL] = [],
                        keyStore: HistoryKeyStore = KeychainHistoryKeyStore(),
                        converter: (HistoryKey) -> HistoryConverter? = { _ in nil }) throws {
        let databaseURL = support.appendingPathComponent(ClipDatabase.snapshotDatabaseName)
        var state = try loadState(in: support)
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
            // Nothing is encrypted yet, so nothing is out of reach: carry on without encryption.
            guard !encrypted, state?.phase == .turningOn else { throw error }
            giveUpTurningOn(&state, because: error, in: support)
            return
        }
        activate(key)
        ProtectedFile.removeReadableCopies()

        var current = state ?? State(phase: .off, fingerprint: key.fingerprint)
        // A database copied into place by hand can disagree with the setting. Encryption then stays
        // or becomes on, and a conversion brings everything into that one form.
        let wasOn = current.phase == .on
        if encrypted, current.phase == .off { current.phase = .turningOn }
        if wasOn, !encrypted, ClipDatabase.fileHasContent(databaseURL) { current.phase = .turningOn }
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
                try save(current, in: support)
                ClippyLog.error("History conversion left \(report.failedFiles) files unconverted", category: ClippyLog.storage)
                return
            }
            current.phase = turningOn ? .on : .off
            current.lastProblem = nil
            try save(current, in: support)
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
                state = current
                giveUpTurningOn(&state, because: error, in: support)
            } else if !turningOn, nowEncrypted {
                current.phase = .on
                current.lastProblem = "Encryption was not turned off. \(error.localizedDescription)"
                try save(current, in: support)
            } else {
                current.lastProblem = error.localizedDescription
                try save(current, in: support)
            }
        }
    }

    private static func giveUpTurningOn(_ state: inout State?, because error: Error, in support: URL) {
        activate(nil)
        state?.phase = .off
        state?.lastProblem = "Encryption was not turned on. \(error.localizedDescription)"
        guard let state else { return }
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
