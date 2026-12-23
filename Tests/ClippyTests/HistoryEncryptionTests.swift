import ClippyCLICore
import GRDB
import XCTest
@testable import Clippy

/// Keys, recovery codes and sealed files.
final class HistoryKeyTests: XCTestCase {
    func testKeysForTheDatabaseAndFilesDiffer() throws {
        let key = HistoryKey.random()
        XCTAssertNotEqual(key, .random())
        XCTAssertNil(HistoryKey(bytes: Data(count: 31)))
        XCTAssertNotNil(key.databasePassphrase.wholeMatch(of: #/x'[0-9a-f]{64}'/#))
        let hex = key.bytes.map { String(format: "%02x", $0) }.joined()
        XCTAssertFalse(key.databasePassphrase.contains(hex), "the database gets a derived key, not the stored one")
        XCTAssertFalse(hex.contains(key.fingerprint))
        XCTAssertEqual(key.fingerprint, HistoryKey(bytes: key.bytes)?.fingerprint)
    }

    func testRecoveryCodeSurvivesHowPeopleTypeIt() throws {
        let key = HistoryKey.random()
        let code = RecoveryCode.random()
        XCTAssertEqual(code.formatted.count, 29)
        let wrapped = try code.wrap(key)
        XCTAssertEqual(try code.unwrap(wrapped), key)
        for typed in [code.formatted, code.formatted.lowercased(), code.characters,
                      " " + code.formatted.replacingOccurrences(of: "-", with: " ") + "\n",
                      code.formatted.replacingOccurrences(of: "-", with: "\u{2013}"),
                      code.formatted.replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")] {
            XCTAssertEqual(RecoveryCode(typed: typed), code, typed)
        }
        XCTAssertNil(RecoveryCode(typed: String(code.characters.dropLast())))
        XCTAssertNil(RecoveryCode(typed: String(code.characters.dropLast()) + "U"))
        XCTAssertThrowsError(try RecoveryCode.random().unwrap(wrapped)) {
            XCTAssertEqual($0 as? HistoryEncryptionError, .wrongRecoveryCode)
        }
    }

    func testASealedFileOpensOnlyUnchangedAndWithItsKey() throws {
        let key = HistoryKey.random()
        let cipher = HistoryCipher(key: key)
        for content in [Data(), Data("a".utf8), Data((0..<5_000).map { UInt8($0 % 251) })] {
            let sealed = try cipher.seal(content)
            XCTAssertTrue(HistoryCipher.isSealed(sealed))
            XCTAssertEqual(sealed.count, content.count + HistoryCipher.overhead)
            XCTAssertEqual(try cipher.open(sealed), content)
            XCTAssertNotEqual(sealed, try cipher.seal(content), "the same content is never sealed the same way twice")
            XCTAssertThrowsError(try HistoryCipher(key: .random()).open(sealed))
            XCTAssertThrowsError(try cipher.open(sealed.dropLast()))
        }
        let sealed = try cipher.seal(Data("short".utf8))
        for index in HistoryCipher.magic.count..<sealed.count {
            var damaged = sealed
            damaged[index] ^= 1
            XCTAssertThrowsError(try cipher.open(damaged), "byte \(index)")
        }
    }

    /// The real Keychain, under a name of its own that is removed again.
    func testKeychainRoundTrip() throws {
        let store = KeychainHistoryKeyStore(service: "com.bytesavvy.clippy.tests.\(UUID().uuidString)")
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: store.service] as CFDictionary)
        }
        XCTAssertNil(try store.read())
        let first = HistoryKey.random()
        try store.save(first)
        XCTAssertEqual(try store.read(), first)
        let second = HistoryKey.random()
        try store.save(second)
        XCTAssertEqual(try store.read(), second)
    }
}

/// Turning encryption on and off, and everything that can go wrong on the way.
@MainActor
final class HistoryEncryptionTests: XCTestCase {
    private let store = MemoryKeyStore()

    // MARK: - The normal path

    func testTurningOnAndOffKeepsEverything() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill()
        let before = try fixture.contents(key: nil)
        XCTAssertGreaterThan(before.count, 25)
        XCTAssertGreaterThan(try fixture.readableFiles().count, 10, "the check below must be able to fail")

        try fixture.turnOn(store)
        XCTAssertEqual(fixture.phase, .on)
        XCTAssertNil(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
        XCTAssertEqual(try fixture.readableFiles(), [], "readable content is left on disk")
        XCTAssertEqual(try fixture.leftovers(), [])
        XCTAssertEqual(try fixture.contents(key: store.key), before)

        // Clippy works on it as before, and what it adds is encrypted as well.
        let database = try fixture.openDatabase()
        XCTAssertTrue(database.isEncrypted)
        XCTAssertTrue(try database.integrityCheck().isHealthy)
        XCTAssertEqual(try database.search(matching: "invoice", limit: 1_000).hits.count, 300)
        var clip = makeTextClip("added while encrypted \(HistoryFixture.marker)")
        try database.saveCapturedClip(&clip, cap: 10_000)
        let image = try database.media.store(pngData: HistoryFixture.png(shade: 200))
        XCTAssertEqual(try database.media.data(for: image.mediaFilename), HistoryFixture.png(shade: 200))
        XCTAssertNotNil(ProtectedFile.imageSource(database.media.url(for: image.mediaFilename)))
        XCTAssertEqual(EditorDraftStore(fileURL: fixture.draftsURL).all().first?.text, "\(HistoryFixture.marker) draft")
        XCTAssertTrue(FlavorStore(directory: database.media.sidecarDirectory).restore(key: "t-flavored") != nil)
        XCTAssertEqual(SensitiveFlagStore(directory: database.media.sidecarDirectory).entry(for: "t-secret")?.userOverride, true)
        try database.createBackup()
        XCTAssertEqual(try database.vacuum().bytesAfter > 0, true)
        XCTAssertEqual(try fixture.readableFiles(), [], "the write-ahead log and new files must be encrypted too")
        try database.dbQueue.close()

        let whileOn = try fixture.contents(key: store.key)
        try fixture.turnOff(store)
        XCTAssertEqual(fixture.phase, .off)
        XCTAssertFalse(HistoryEncryption.isActive)
        XCTAssertEqual(try fixture.leftovers(), [])
        for url in try fixture.files() where ProtectedFile.isSealed(url) { XCTFail("\(url.lastPathComponent) is still sealed") }
        XCTAssertFalse(HistoryFormat.isEncryptedDatabase(atPath: fixture.databaseURL.path))
        XCTAssertEqual(try fixture.contents(key: nil), whileOn)
        let plain = try fixture.openDatabase()
        XCTAssertFalse(plain.isEncrypted)
        XCTAssertTrue(try plain.integrityCheck().isHealthy)
        XCTAssertEqual(try plain.search(matching: "added while encrypted", limit: 5).hits.count, 1)
        try plain.dbQueue.close()
    }

    func testAFreshHistoryStartsEncryptedWhileOn() throws {
        let fixture = try HistoryFixture(self)
        try fixture.turnOn(store)
        let database = try fixture.openDatabase()
        XCTAssertTrue(database.isEncrypted)
        var clip = makeTextClip(HistoryFixture.marker)
        try database.saveCapturedClip(&clip, cap: 10)
        try database.dbQueue.close()
        XCTAssertEqual(try fixture.readableFiles(), [])
    }

    func testNothingHappensWithoutARequest() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let hash = HistoryFixture.hash(try Data(contentsOf: fixture.databaseURL))
        store.refusal = .keychain(errSecInteractionNotAllowed)  // it must not even be asked
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertFalse(HistoryEncryption.isActive)
        XCTAssertEqual(HistoryFixture.hash(try Data(contentsOf: fixture.databaseURL)), hash)
        XCTAssertNil(fixture.phase)
    }

    func testTurningOnRemovesReadableCaches() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 5)
        let elsewhere = try HistoryFixture(self)
        let cache = elsewhere.support.appendingPathComponent("LinkPreviews", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(HistoryFixture.marker.utf8).write(to: cache.appendingPathComponent("link.json"))
        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        try HistoryEncryption.prepare(support: fixture.support, caches: [cache], keyStore: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(HistoryEncryption.contentCaches.count, 3)
    }

    /// Files put back by hand, from Time Machine for example, can be in the other form than the setting says.
    func testAHistoryPutBackByHandEndsUpInOneForm() throws {
        let plain = try HistoryFixture(self)
        try plain.fill(clips: 30)
        let before = try plain.contents(key: nil)
        let database = try Data(contentsOf: plain.databaseURL)

        // A plain database under an encrypted setting.
        try plain.turnOn(store)
        try database.write(to: plain.databaseURL)
        try HistoryEncryption.prepare(support: plain.support, keyStore: store)
        XCTAssertEqual(plain.phase, .on)
        XCTAssertEqual(try plain.readableFiles(), [])
        XCTAssertEqual(try plain.contents(key: store.key), before)

        // The same while another program keeps it from being converted: nothing gets out of reach.
        try database.write(to: plain.databaseURL)
        try HistoryEncryption.prepare(support: plain.support, keyStore: store) { key in
            var converter = HistoryConverter(support: plain.support, key: key)
            converter.availableSpace = { _ in 0 }
            return converter
        }
        XCTAssertEqual(plain.phase, .on)
        XCTAssertTrue(HistoryEncryption.isActive)
        XCTAssertNotNil(try HistoryEncryption.loadState(in: plain.support)?.lastProblem)
        XCTAssertEqual(try plain.contents(key: store.key), before)
        try HistoryEncryption.prepare(support: plain.support, keyStore: store)
        XCTAssertEqual(try plain.readableFiles(), [])

        // An encrypted database with no settings file, or with encryption off.
        let state = HistoryEncryption.stateURL(in: plain.support)
        try FileManager.default.removeItem(at: state)
        try HistoryEncryption.prepare(support: plain.support, keyStore: store)
        XCTAssertEqual(plain.phase, .on)
        try HistoryEncryption.save(.init(phase: .off, fingerprint: XCTUnwrap(store.key).fingerprint), in: plain.support)
        try HistoryEncryption.prepare(support: plain.support, keyStore: store)
        XCTAssertEqual(plain.phase, .on)
        XCTAssertEqual(try plain.contents(key: store.key), before)
    }

    /// The restart that starts a conversion opens Clippy only after the running copy is gone.
    func testTheRestartWaitsForTheRunningCopyToQuit() throws {
        let folder = try HistoryFixture(self).support
        let opened = folder.appendingPathComponent("My \"odd\" $(name).app")
        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        let helper = AppRelauncher.helper(waitingFor: running.processIdentifier, toOpen: opened, opener: "/usr/bin/touch")
        try helper.run()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.path))
        running.terminate()
        running.waitUntilExit()
        helper.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: opened.path))
    }

    // MARK: - Keys that do not fit

    func testAWrongMissingOrRefusedKeyChangesNothingAndTheRecoveryCodeOpensIt() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill()
        let before = try fixture.contents(key: nil)
        let code = try fixture.turnOn(store)
        let right = try XCTUnwrap(store.key)
        let hash = HistoryFixture.hash(try Data(contentsOf: fixture.databaseURL))

        for (key, refusal, expected) in [
            (HistoryKey.random(), nil, HistoryEncryptionError.wrongKey),
            (nil, nil, .keyMissing),
            (right, .keychain(errSecAuthFailed), .keychain(errSecAuthFailed)),
        ] as [(HistoryKey?, HistoryEncryptionError?, HistoryEncryptionError)] {
            HistoryEncryption.activate(nil)
            store.key = key
            store.refusal = refusal
            XCTAssertThrowsError(try HistoryEncryption.prepare(support: fixture.support, keyStore: store)) {
                XCTAssertEqual($0 as? HistoryEncryptionError, expected)
            }
            XCTAssertThrowsError(try fixture.openDatabase(), "no key, no database")
            XCTAssertEqual(HistoryFixture.hash(try Data(contentsOf: fixture.databaseURL)), hash)
        }

        // Even past those checks SQLCipher itself refuses the wrong key and leaves the file alone.
        HistoryEncryption.activate(.random())
        XCTAssertThrowsError(try fixture.openDatabase()) {
            XCTAssertEqual(($0 as? DatabaseError)?.resultCode, .SQLITE_NOTADB)
        }
        XCTAssertEqual(HistoryFixture.hash(try Data(contentsOf: fixture.databaseURL)), hash)
        HistoryEncryption.activate(nil)

        store.key = nil
        store.refusal = nil
        XCTAssertThrowsError(try HistoryEncryption.recover(with: .random(), in: fixture.support, keyStore: store))
        XCTAssertNil(store.key)
        try HistoryEncryption.recover(with: code, in: fixture.support, keyStore: store)
        XCTAssertEqual(store.key, right)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(try fixture.contents(key: store.key), before)

        // A replaced code: the new one works, the old one stops working.
        let newer = RecoveryCode.random()
        try HistoryEncryption.replaceRecoveryCode(with: newer, in: fixture.support)
        XCTAssertThrowsError(try HistoryEncryption.recover(with: code, in: fixture.support, keyStore: MemoryKeyStore()))
        XCTAssertNoThrow(try HistoryEncryption.recover(with: newer, in: fixture.support, keyStore: MemoryKeyStore()))
    }

    func testAKeychainProblemWhileTurningOnLeavesThePlainHistoryUsable() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let before = try fixture.contents(key: nil)
        for lose in [{ self.store.key = nil }, { self.store.refusal = .keychain(errSecAuthFailed) }] {
            store.refusal = nil
            try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
            lose()
            try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
            XCTAssertEqual(fixture.phase, .off)
            XCTAssertNotNil(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
            XCTAssertFalse(HistoryEncryption.isActive)
            XCTAssertEqual(try fixture.contents(key: nil), before)
        }
    }

    func testCancellingTheRestartChangesNothing() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let before = try fixture.contents(key: nil)
        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        HistoryEncryption.cancelRequest(in: fixture.support)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(try fixture.contents(key: nil), before)
        XCTAssertFalse(HistoryFormat.isEncryptedDatabase(atPath: fixture.databaseURL.path))

        try fixture.turnOn(store)
        try HistoryEncryption.requestTurnOff(in: fixture.support)
        HistoryEncryption.cancelRequest(in: fixture.support)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(fixture.phase, .on)
        XCTAssertEqual(try fixture.readableFiles(), [])
        XCTAssertEqual(try fixture.contents(key: store.key), before)
    }

    // MARK: - Conversions that cannot run

    func testAnotherProgramWithTheHistoryOpenStopsTheConversion() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill()
        let before = try fixture.contents(key: nil)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        holder.arguments = [fixture.databaseURL.path]
        let input = Pipe(), output = Pipe()
        holder.standardInput = input
        holder.standardOutput = output
        try holder.run()
        defer { holder.terminate() }
        input.fileHandleForWriting.write(Data("SELECT count(*) FROM clips;\n".utf8))
        XCTAssertFalse(output.fileHandleForReading.availableData.isEmpty)

        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store) { key in
            var converter = HistoryConverter(support: fixture.support, key: key)
            converter.exclusiveAccessTimeout = 0.5
            return converter
        }
        XCTAssertEqual(fixture.phase, .off)
        let problem = try XCTUnwrap(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
        XCTAssertTrue(problem.contains("sqlite3"), "names the program: \(problem)")
        XCTAssertFalse(HistoryEncryption.isActive)

        // The other program is still fine, and once it is gone the next try works.
        input.fileHandleForWriting.write(Data("SELECT count(*) FROM clips;\n".utf8))
        XCTAssertFalse(output.fileHandleForReading.availableData.isEmpty)
        input.fileHandleForWriting.closeFile()
        holder.waitUntilExit()
        XCTAssertEqual(try fixture.contents(key: nil), before)
        try fixture.turnOn(store)
        XCTAssertEqual(fixture.phase, .on)
        XCTAssertEqual(try fixture.contents(key: store.key), before)
    }

    func testTooLittleSpaceStopsTheConversion() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 50)
        let before = try fixture.contents(key: nil)
        func full(_ key: HistoryKey) -> HistoryConverter? {
            var converter = HistoryConverter(support: fixture.support, key: key)
            converter.availableSpace = { _ in 1_000_000 }
            return converter
        }
        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store, converter: full)
        XCTAssertEqual(fixture.phase, .off)
        XCTAssertEqual(try fixture.contents(key: nil), before)

        try fixture.turnOn(store)
        try HistoryEncryption.requestTurnOff(in: fixture.support)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store, converter: full)
        XCTAssertEqual(fixture.phase, .on, "still encrypted, and still usable")
        XCTAssertTrue(HistoryEncryption.isActive)
        XCTAssertNotNil(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
        XCTAssertEqual(try fixture.contents(key: store.key), before)
    }

    /// The comparison that guards the swap has to notice any difference.
    func testVerificationCatchesEveryKindOfDifference() throws {
        let changes = [
            "UPDATE converted.clips SET contentText = contentText || 'x' WHERE id = 17",
            "UPDATE converted.clips SET contentRTF = NULL WHERE id = 17",
            "DELETE FROM converted.clips WHERE id = 17",
            "INSERT INTO converted.clips (contentText, typeIdentifier, createdAt) VALUES ('extra', 't', '2026-01-01')",
            "DELETE FROM converted.clip_category WHERE clipID = 1",
            "UPDATE converted.category SET name = 'Other' WHERE name = 'Kept'",
            "DROP INDEX converted.clips_kind_created",
            "UPDATE converted.sqlite_sequence SET seq = 1 WHERE name = 'clips'",
        ]
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 60, images: 0)
        let key = HistoryKey.random()
        for change in [nil] + changes.map(Optional.some) {
            let target = fixture.support.appendingPathComponent("target.db")
            try? FileManager.default.removeItem(at: target)
            var configuration = Configuration()
            configuration.foreignKeysEnabled = false
            let queue = try DatabaseQueue(path: fixture.databaseURL.path, configuration: configuration)
            defer { try? queue.close() }
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "ATTACH DATABASE ? AS converted KEY ?", arguments: [target.path, key.databasePassphrase])
                _ = try Row.fetchOne(db, sql: "SELECT sqlcipher_export('converted')")
                if let change {
                    try db.execute(sql: change)
                    XCTAssertThrowsError(try HistoryConverter.verify(db), change)
                } else {
                    XCTAssertNoThrow(try HistoryConverter.verify(db))
                }
            }
        }
    }

    /// One unreadable image must neither stop the rest nor be dropped.
    func testAFileThatCannotBeConvertedIsKeptAndTriedAgain() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let before = try fixture.contents(key: nil)
        let image = try XCTUnwrap(try fixture.files().first { $0.path.contains("/media/") && $0.pathExtension == "png" && !$0.path.contains("Backups") })
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: image.path)
        try fixture.turnOn(store)
        XCTAssertEqual(fixture.phase, .turningOn)
        XCTAssertTrue(try XCTUnwrap(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem).contains("1 file"))
        XCTAssertTrue(HistoryEncryption.isActive)
        let database = try fixture.openDatabase()
        XCTAssertTrue(database.isEncrypted)
        try database.dbQueue.close()

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: image.path)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(fixture.phase, .on)
        XCTAssertEqual(try fixture.readableFiles(), [])
        XCTAssertEqual(try fixture.contents(key: store.key), before)
    }

    /// Turning off with one file that cannot be converted: the history is plain and usable, and that
    /// file is neither lost nor overwritten, whatever happens to the key in between.
    func testAFileLeftOverFromTurningOffIsNeverLost() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let before = try fixture.contents(key: nil)
        try fixture.turnOn(store)
        let sidecar = fixture.mediaURL.appendingPathComponent(MediaStore.sidecarDirectoryName, isDirectory: true)
        let flags = sidecar.appendingPathComponent(SensitiveFlagStore.fileName)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: flags.path)
        try fixture.turnOff(store)
        XCTAssertEqual(fixture.phase, .turningOff)
        XCTAssertFalse(HistoryEncryption.isActive, "new files are plain again")
        XCTAssertFalse(try fixture.openDatabase().isEncrypted)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: flags.path)
        XCTAssertNoThrow(try ProtectedFile.read(flags), "still readable with the key")

        // Turned on again and cancelled: the file must not be forgotten.
        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        HistoryEncryption.cancelRequest(in: fixture.support)
        XCTAssertEqual(fixture.phase, .turningOff)

        // Without the key Clippy still starts, and does not write over what it cannot read.
        let sealed = try Data(contentsOf: flags)
        store.refusal = .keychain(errSecAuthFailed)
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        SensitiveFlagStore(directory: sidecar).setOverride(key: "t-other", isSensitive: true)
        XCTAssertEqual(try Data(contentsOf: flags), sealed)
        store.refusal = nil
        let key = store.key
        store.key = nil
        XCTAssertThrowsError(try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store),
                             "a new key would put the file out of reach")
        store.key = key

        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(fixture.phase, .off)
        XCTAssertFalse(try fixture.files().contains(where: ProtectedFile.isSealed))
        XCTAssertEqual(try fixture.contents(key: nil), before)
    }

    /// A turn-off that fails after the readable copy was written must not leave that copy behind.
    func testAFailedTurnOffLeavesNothingReadable() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 20)
        let before = try fixture.contents(key: nil)
        try fixture.turnOn(store)
        for step in [HistoryConverter.Step.databaseExported, .databaseVerified] {
            try HistoryEncryption.requestTurnOff(in: fixture.support)
            try HistoryEncryption.prepare(support: fixture.support, keyStore: store) { key in
                var converter = HistoryConverter(support: fixture.support, key: key)
                converter.onStep = { if $0 == step { throw CocoaError(.fileWriteOutOfSpace) } }
                return converter
            }
            XCTAssertEqual(fixture.phase, .on)
            XCTAssertNotNil(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
            XCTAssertEqual(try fixture.readableFiles(), [])
            XCTAssertEqual(try fixture.leftovers(), [])
        }
        // One left by a process that was killed is found at the next start.
        try Data("SQLite format 3 \(HistoryFixture.marker)".utf8)
            .write(to: fixture.databaseURL.appendingPathExtension("converting"))
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
        XCTAssertEqual(fixture.phase, .on)
        XCTAssertEqual(try fixture.readableFiles(), [])
        XCTAssertEqual(try fixture.contents(key: store.key), before)
    }

    /// A live file can be damaged or edited while the backup of it is still good.
    func testAGoodBackupFileIsNotReplacedByAChangedLiveFile() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 5, images: 1)
        let live = try XCTUnwrap(try fixture.files().first {
            $0.pathExtension == "png" && !$0.path.contains("Backups") && !$0.path.contains("-thumb")
        })
        try Data("changed".utf8).write(to: live)
        let before = try fixture.contents(key: nil)
        try fixture.turnOn(store)
        XCTAssertEqual(try fixture.contents(key: store.key), before)
        try fixture.turnOff(store)
        XCTAssertEqual(try fixture.contents(key: nil), before)
    }

    func testBackupsKeepTheirDatesAndForeignOnesAreLeftAlone() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 5)
        let backup = try XCTUnwrap(HistoryConverter.backupFolders(in: fixture.support).first)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: backup.appendingPathComponent("clippy.sqlite").path)

        // A backup from another Mac, encrypted with its key.
        let other = try HistoryFixture(self)
        try other.fill(clips: 5)
        try other.turnOn(MemoryKeyStore())
        let foreign = backup.deletingLastPathComponent().appendingPathComponent("clippy-foreign", isDirectory: true)
        try FileManager.default.copyItem(at: XCTUnwrap(HistoryConverter.backupFolders(in: other.support).first), to: foreign)
        let foreignHash = HistoryFixture.hash(try Data(contentsOf: foreign.appendingPathComponent("clippy.sqlite")))

        try fixture.turnOn(store)
        XCTAssertEqual(fixture.phase, .on)
        try fixture.turnOff(store)
        XCTAssertEqual(fixture.phase, .off, "a backup with another key must not keep encryption from being turned off")
        XCTAssertEqual(HistoryFixture.hash(try Data(contentsOf: foreign.appendingPathComponent("clippy.sqlite"))), foreignHash)
        let database = try fixture.openDatabase()
        let snapshot = try XCTUnwrap(database.listBackups().first { $0.id == backup.lastPathComponent })
        XCTAssertEqual(snapshot.createdAt.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1)
        try database.dbQueue.close()
    }

    // MARK: - Interruptions

    private struct Stopped: Error {}

    /// Stops the conversion at each of its steps, as a crash would, then starts it again.
    func testStoppingAtAnyStepLosesNothing() throws {
        let original = try HistoryFixture(self)
        try original.fill(clips: 40, images: 2)
        let before = try original.contents(key: nil)
        let key = HistoryKey.random()
        store.key = key
        let encrypted = try original.copy(self)
        try encrypted.turnOn(store)

        let steps: [HistoryConverter.Step] = [.databaseExported, .databaseVerified, .originalKept, .databaseSwapped,
                                              .originalRemoved, .fileConverted]
        for (start, form) in [(original, HistoryConverter.Form.encrypted), (encrypted, .plain)] {
            for step in steps {
                // The first, second and fourth time: live database, backup, and files midway.
                for occurrence in [1, 2, 4] {
                    let label = "\(form) stopped at \(step) #\(occurrence)"
                    let fixture = try start.copy(self)
                    if form == .encrypted {
                        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
                    } else {
                        try HistoryEncryption.requestTurnOff(in: fixture.support)
                    }
                    var converter = HistoryConverter(support: fixture.support, key: key)
                    var seen = 0
                    converter.onStep = {
                        guard $0 == step else { return }
                        seen += 1
                        if seen == occurrence { throw Stopped() }
                    }
                    do { _ = try converter.run(to: form) } catch is Stopped {}
                    // Before anything repairs it, the live database already opens in one form or the other.
                    try fixture.checkLiveDatabase(key: key, clips: 43, label)
                    try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
                    XCTAssertEqual(fixture.phase, form == .encrypted ? .on : .off, label)
                    XCTAssertEqual(try fixture.contents(key: key), before, label)
                    XCTAssertEqual(try fixture.leftovers(), [], label)
                    if form == .encrypted { XCTAssertEqual(try fixture.readableFiles(), [], label) }
                    try FileManager.default.removeItem(at: fixture.support)
                }
            }
        }
    }

    /// A copy that turns out not to open after the swap: the original has to come back.
    func testADamagedConvertedDatabaseBringsTheOriginalBack() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 40)
        let before = try fixture.contents(key: nil)
        try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
        var converter = HistoryConverter(support: fixture.support, key: try XCTUnwrap(store.key))
        converter.onStep = { step in
            guard step == .databaseSwapped else { return }
            let handle = try FileHandle(forWritingTo: fixture.databaseURL)
            try handle.seek(toOffset: 9_000)
            try handle.write(contentsOf: Data(repeating: 0x55, count: 20_000))
            try handle.close()
        }
        try HistoryEncryption.prepare(support: fixture.support, keyStore: store) { _ in converter }
        XCTAssertEqual(fixture.phase, .off)
        XCTAssertNotNil(try HistoryEncryption.loadState(in: fixture.support)?.lastProblem)
        XCTAssertEqual(try fixture.contents(key: nil), before)
        XCTAssertEqual(try fixture.leftovers(), [])
    }

    /// The real thing: a separate process converts and is killed with SIGKILL at random moments.
    func testKillingTheConversionAtRandomMomentsLosesNothing() throws {
        let plain = try HistoryFixture(self)
        try plain.fill(clips: 3_000, images: 40)
        let before = try plain.contents(key: nil)
        let key = HistoryKey.random()
        store.key = key
        let encrypted = try plain.copy(self)
        try encrypted.turnOn(store)

        for (name, start) in [("on", plain), ("off", encrypted)] {
            func request(_ fixture: HistoryFixture) throws {
                if name == "on" {
                    try HistoryEncryption.requestTurnOn(recoveryCode: .random(), in: fixture.support, keyStore: store)
                } else {
                    try HistoryEncryption.requestTurnOff(in: fixture.support)
                }
            }
            // One run left alone, to know how long there is to interrupt.
            let whole = try start.copy(self)
            try request(whole)
            let child = try ConversionChild(whole, key: key)
            let began = Date()
            child.process.waitUntilExit()
            let duration = Date().timeIntervalSince(began)
            XCTAssertEqual(child.process.terminationStatus, 0)
            XCTAssertEqual(whole.phase, name == "on" ? .on : .off, "the child did not convert")
            XCTAssertEqual(try whole.contents(key: key), before)

            var stages: [String: Int] = [:]
            for round in 0..<16 {
                let fixture = try start.copy(self)
                try request(fixture)
                let child = try ConversionChild(fixture, key: key)
                // Spread over the whole run, and closer together early on, while the database is converted.
                let moment = (Double(round) + .random(in: 0..<1)) / 16
                Thread.sleep(forTimeInterval: duration * moment * moment)
                kill(child.process.processIdentifier, SIGKILL)
                child.process.waitUntilExit()
                let label = "\(name) round \(round)"
                try fixture.checkLiveDatabase(key: key, clips: 3_041, label)
                let converted = HistoryFormat.isEncryptedDatabase(atPath: fixture.databaseURL.path) == (name == "on")
                let done = child.process.terminationReason == .exit
                stages[done ? "finished first" : converted ? "killed after the database swap" : "killed before the database swap", default: 0] += 1
                try HistoryEncryption.prepare(support: fixture.support, keyStore: store)
                XCTAssertEqual(try fixture.contents(key: key), before, label)
                XCTAssertEqual(try fixture.leftovers(), [], label)
                if name == "on" { XCTAssertEqual(try fixture.readableFiles(), [], label) }
                try FileManager.default.removeItem(at: fixture.support)
            }
            print("PERF killed while turning \(name) (whole run \(Int(duration * 1000)) ms): \(stages.sorted { $0.key < $1.key })")
            XCTAssertGreaterThan(stages.filter { $0.key.hasPrefix("killed") }.values.reduce(0, +), 5, "too few kills landed: \(stages)")
        }
    }

    /// Not a test by itself: the process the test above starts and kills.
    func testChildConverts() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["CLIPPY_CONVERT_SUPPORT"], let hex = environment["CLIPPY_CONVERT_KEY"],
              let bytes = Data(base64Encoded: hex), let key = HistoryKey(bytes: bytes) else { return }
        let support = URL(fileURLWithPath: folder, isDirectory: true)
        try Data().write(to: ConversionChild.readyFile(support))
        try HistoryEncryption.prepare(support: support, keyStore: MemoryKeyStore(key))
    }
}

private extension HistoryFixture {
    /// The live database opens and holds every clip, whatever state the conversion is in.
    /// Looks at a copy, so the check itself cannot tidy anything up.
    func checkLiveDatabase(key: HistoryKey, clips: Int, _ label: String) throws {
        let folder = support.appendingPathComponent("look", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("look.db")
        for suffix in ["", "-wal", "-journal"] where FileManager.default.fileExists(atPath: databaseURL.path + suffix) {
            try FileManager.default.copyItem(atPath: databaseURL.path + suffix, toPath: copy.path + suffix)
        }
        let encrypted = HistoryFormat.isEncryptedDatabase(atPath: copy.path)
        let queue = try DatabaseQueue(path: copy.path, configuration: ClipDatabase.makeConfiguration(key: encrypted ? key : nil))
        defer { try? queue.close() }
        try queue.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT count(*) FROM clips"), clips, label)
            XCTAssertEqual(try String.fetchAll(db, sql: "PRAGMA quick_check"), ["ok"], label)
        }
    }
}

/// Runs `testChildConverts` in a process of its own.
private struct ConversionChild {
    let process = Process()

    /// Outside the support folder, so it does not count as part of the history.
    static func readyFile(_ support: URL) -> URL { support.appendingPathExtension("ready") }

    /// Returns once the child is about to convert.
    init(_ fixture: HistoryFixture, key: HistoryKey) throws {
        let ready = Self.readyFile(fixture.support)
        defer { try? FileManager.default.removeItem(at: ready) }
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        process.arguments = ["-XCTest", "ClippyTests.HistoryEncryptionTests/testChildConverts",
                             Bundle(for: HistoryEncryptionTests.self).bundlePath]
        var environment = ProcessInfo.processInfo.environment
        environment["CLIPPY_CONVERT_SUPPORT"] = fixture.support.path
        environment["CLIPPY_CONVERT_KEY"] = key.bytes.base64EncodedString()
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: ready.path) {
            guard process.isRunning, Date() < deadline else { throw XCTSkip("the test runner could not start a second copy of itself") }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }
}
