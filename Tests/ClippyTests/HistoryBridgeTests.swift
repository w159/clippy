import ClippyCLICore
import GRDB
import XCTest
@testable import Clippy

/// The channel the command line tool and the MCP server use while the history is encrypted.
@MainActor
final class HistoryBridgeTests: XCTestCase {
    private var fixture: HistoryFixture!
    private var database: ClipDatabase!
    private var server: HistoryBridgeServer!

    override func setUp() async throws {
        try await super.setUp()
        fixture = try HistoryFixture(self)
        try fixture.fill(clips: 40, images: 1)
        try fixture.turnOn(MemoryKeyStore())
        database = try fixture.openDatabase()
        server = HistoryBridgeServer(database: database, key: try XCTUnwrap(HistoryEncryption.key))
        try server.start()
    }

    override func tearDown() async throws {
        server?.stop()
        try? database?.dbQueue.close()
        server = nil
        database = nil
        try await super.tearDown()
    }

    private func client() throws -> HistoryBridgeClient { try HistoryBridgeClient(supportDirectory: fixture.support) }

    private func refusal(_ body: () throws -> Void) -> String? {
        do { try body() } catch HistoryBridgeError.refused(let message) { return message } catch { return "other: \(error)" }
        return nil
    }

    // MARK: - Protocol

    func testReadsAndWritesReachTheEncryptedDatabase() throws {
        let client = try client()
        XCTAssertEqual(try client.rows("SELECT count(*) AS n FROM clips", []).first?["n"], .integer(42))
        let row = try XCTUnwrap(try client.rows("SELECT id, contentText, contentRTF, userTitle FROM clips WHERE id = ?", [.integer(1)]).first)
        XCTAssertEqual(row["contentText"]?.string?.hasPrefix("clip 0 \(HistoryFixture.marker) caf\u{E9} \u{1F600} line\nnumber0"), true)
        XCTAssertEqual(row["contentRTF"], .null, "blobs are not carried")
        XCTAssertEqual(row["userTitle"], .text("Title 0"))

        XCTAssertNoThrow(try client.request(["op": "query", "sql": "BEGIN IMMEDIATE", "args": []]))
        let reply = try client.request([
            "op": "query",
            "sql": "INSERT INTO clips (contentText, typeIdentifier, createdAt) VALUES (?, 'public.utf8-plain-text', ?)",
            "args": ["from a helper", "2026-01-01 00:00:00.000"],
        ])
        XCTAssertEqual(reply["changes"] as? Int, 1)
        XCTAssertNoThrow(try client.request(["op": "query", "sql": "COMMIT", "args": []]))
        XCTAssertEqual(try database.search(matching: "from a helper", limit: 5).hits.count, 1, "the app sees it")
        XCTAssertEqual(try fixture.readableFiles(), [])
    }

    func testRefusesWhatHelpersNeverNeed() throws {
        let client = try client()
        for sql in ["ATTACH DATABASE '/tmp/x.db' AS x", "PRAGMA rekey = 'x'", "PRAGMA key", "PRAGMA cipher_version",
                    "VACUUM INTO '/tmp/x.db'", "DROP TABLE clips", "CREATE TABLE x (y)", "EXPLAIN SELECT 1", "",
                    "/* */ ATTACH DATABASE '/tmp/x.db' AS x", "SELECT 1; DROP TABLE clips"] {
            XCTAssertNotNil(refusal { _ = try client.rows(sql, []) }, sql)
        }
        XCTAssertNotNil(refusal { _ = try client.rows("SELECT sqlcipher_export('main')", []) })
        XCTAssertNotNil(refusal { _ = try client.request(["op": "rekey"]) })
        for name in ["../clippy.sqlite", "", ".", "..", "_sidecar", "nope.png"] {
            XCTAssertNotNil(refusal { _ = try client.request(["op": "media", "name": name]) }, name)
        }
        XCTAssertEqual(try client.rows("SELECT count(*) AS n FROM clips", []).first?["n"], .integer(42), "still answers")
        XCTAssertTrue(try database.integrityCheck().isHealthy)
    }

    func testFlagsAndMediaComeOutReadable() throws {
        let client = try client()
        XCTAssertTrue(try client.sensitiveFlags().isSensitive(contentKey: "t-secret"))
        let name = try XCTUnwrap(try client.rows("SELECT mediaFilename FROM clips WHERE contentKind = 'image'", []).first?["mediaFilename"]?.string)
        let path = try XCTUnwrap(try client.request(["op": "media", "name": name])["path"] as? String)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), HistoryFixture.png(shade: 0))
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        ProtectedFile.removeReadableCopies()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    /// A helper that dies or stalls inside a transaction must neither keep its half-done work nor lock Clippy out.
    func testAnAbandonedTransactionIsRolledBack() throws {
        do {
            let client = try client()
            _ = try client.request(["op": "query", "sql": "BEGIN IMMEDIATE", "args": []])
            _ = try client.request(["op": "query", "sql": "DELETE FROM clips", "args": []])
        }
        var clip = makeTextClip("after a dead helper")
        try database.saveCapturedClip(&clip, cap: 10_000)
        XCTAssertEqual(try database.dbQueue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM clips") }, 43)

        let stalled = try client()
        _ = try stalled.request(["op": "query", "sql": "BEGIN IMMEDIATE", "args": []])
        _ = try stalled.request(["op": "query", "sql": "DELETE FROM clips", "args": []])
        var next = makeTextClip("after a stalled helper")
        try database.saveCapturedClip(&next, cap: 10_000)
        XCTAssertEqual(try database.dbQueue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM clips") }, 44)
        XCTAssertThrowsError(try stalled.request(["op": "hello"]))
    }

    func testAVeryLargeClipComesThrough() throws {
        let text = String(repeating: "0123456789abcdef", count: 5 * 1024 * 1024)
        var clip = makeTextClip(text)
        try database.saveCapturedClip(&clip, cap: 10_000)
        let row = try client().rows("SELECT contentText FROM clips WHERE id = ?", [.integer(XCTUnwrap(clip.id))]).first
        XCTAssertEqual(row?["contentText"]?.string?.utf8.count, text.utf8.count)
    }

    func testSwitchingItOffClosesEveryConnection() throws {
        let client = try client()
        server.stop()
        XCTAssertThrowsError(try client.rows("SELECT 1", [])) { XCTAssertEqual($0 as? HistoryBridgeError, .unavailable) }
        XCTAssertThrowsError(try self.client()) { XCTAssertEqual($0 as? HistoryBridgeError, .unavailable) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: HistoryBridge.socketURL(supportDirectory: fixture.support).path))
        try server.start()
        XCTAssertEqual(try self.client().rows("SELECT count(*) AS n FROM clips", []).first?["n"], .integer(42))
    }

    func testOnlyThisUserCanConnect() throws {
        let path = HistoryBridge.socketURL(supportDirectory: fixture.support).path
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
    }

    func testManyHelpersAtOnce() throws {
        // Each index, and so each client, is used by one iteration only.
        nonisolated(unsafe) let clients = try (0..<8).map { _ in try client() }
        DispatchQueue.concurrentPerform(iterations: clients.count) { index in
            for _ in 0..<20 {
                let rows = try? clients[index].rows("SELECT id FROM clips ORDER BY id LIMIT ?", [.integer(Int64(index + 1))])
                XCTAssertEqual(rows?.count, index + 1)
            }
        }
    }

    // MARK: - The real programs

    private func run(_ executable: URL, _ arguments: [String], environment: [String: String] = [:],
                     input: String? = nil) async throws -> (status: Int32, output: String, errors: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let output = Pipe(), errors = Pipe(), stdin = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let out = output.fileHandleForReading.readDataToEndOfFile()
        let err = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }

    private var commandLineTool: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("clippy-cli")
    }

    func testTheCommandLineToolReadsPlainAndEncryptedHistoriesAlike() async throws {
        guard FileManager.default.isExecutableFile(atPath: commandLineTool.path) else { throw XCTSkip("clippy-cli was not built") }
        let plain = try HistoryFixture(self)
        try plain.fill(clips: 40, images: 1)
        for arguments in [["list", "--json"], ["list", "--kind", "image", "--json"], ["search", "invoice", "--json"],
                          ["search", "\"number3 invoice\"", "--json"], ["get", "11", "--json"], ["get", "5"], ["stats", "--json"]] {
            let direct = try await run(commandLineTool, arguments + ["--db", plain.databaseURL.path])
            let bridged = try await run(commandLineTool, arguments + ["--db", fixture.databaseURL.path])
            XCTAssertEqual(direct.status, 0, "\(arguments): \(direct.errors)")
            XCTAssertEqual(bridged.status, 0, "\(arguments): \(bridged.errors)")
            XCTAssertEqual(bridged.output, direct.output, "\(arguments)")
            XCTAssertFalse(direct.output.isEmpty)
        }
        server.stop()
        let without = try await run(commandLineTool, ["list", "--db", fixture.databaseURL.path])
        XCTAssertEqual(without.status, 1)
        XCTAssertTrue(without.errors.contains("Open Clippy"), without.errors)
    }

    func testTheMcpServerReadsAndWritesTheEncryptedHistory() async throws {
        let bundle = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("integrations/clippy-plugin/mcp/index.mjs")
        let version = try? await run(URL(fileURLWithPath: "/usr/bin/env"), ["node", "--version"]).output
        guard let major = version?.dropFirst().split(separator: ".").first.flatMap({ Int($0) }), major >= 22 else {
            throw XCTSkip("needs Node 22 or later, found \(version ?? "none")")
        }
        let messages = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"clippy_create_clip","arguments":{"text":"written by the MCP server"}}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"clippy_search_clips","arguments":{"query":"number3"}}}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"clippy_stats","arguments":{}}}"#,
        ]
        // The server answers in order and quits when its input ends, so give it time to answer.
        let script = messages.map { "echo '\($0)'; sleep 0.5" }.joined(separator: "; ") + "; sleep 1"
        let result = try await run(URL(fileURLWithPath: "/bin/sh"), ["-c", "(\(script)) | node '\(bundle.path)'"],
                                   environment: ["CLIPPY_DB_PATH": fixture.databaseURL.path])
        XCTAssertTrue(result.output.contains("number3"), "\(result.output.prefix(2_000))\n\(result.errors)")
        XCTAssertFalse(result.output.contains("\"isError\":true"), "\(result.output.prefix(2_000))")
        XCTAssertEqual(try database.search(matching: "written by the MCP server", limit: 5).hits.count, 1)
    }
}

/// Copies that leave the encrypted history: archives and backups.
@MainActor
final class EncryptedHistoryCopiesTests: XCTestCase {
    private let store = MemoryKeyStore()

    func testArchivesStayReadableAndImportBack() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 30, images: 2)
        try fixture.turnOn(store)
        let database = try fixture.openDatabase()
        let category = try XCTUnwrap(try database.createCategory(named: "Pictures", colorHex: "#FF0000", iconKind: .symbol, iconValue: "photo").id)
        for clip in try database.allClips() where clip.contentKind != .text { try database.setClip(clip.id!, inCategory: category, true) }
        let package = fixture.support.appendingPathComponent("archive.clippy")
        let result = try ClippyArchive.exportPackage(from: database, to: package)
        XCTAssertEqual(result.mediaFiles, 3)
        XCTAssertEqual(result.missingMedia, [])
        let files = try FileManager.default.contentsOfDirectory(at: package.appendingPathComponent("media"), includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 3)
        for file in files { XCTAssertFalse(ProtectedFile.isSealed(file)) }
        XCTAssertTrue(files.contains { (try? Data(contentsOf: $0)) == HistoryFixture.png(shade: 1) })

        // Into another, plain history, as on another Mac.
        HistoryEncryption.activate(nil)
        let other = try makeTestDatabase(self)
        _ = try ClippyArchive.importPackage(at: package, into: other)
        XCTAssertEqual(try other.allClips().filter { $0.contentKind == .image }.count, 2)
        try database.dbQueue.close()
    }

    /// Backups made in one form restore into a history in the other form.
    func testBackupsRestoreAcrossTurningOnAndOff() throws {
        let fixture = try HistoryFixture(self)
        try fixture.fill(clips: 30, images: 2)
        // A plain backup kept elsewhere, so turning on does not convert it.
        let backups = ClipDatabase.backupsDirectory(forDatabaseAt: fixture.databaseURL)
        let folder = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).first)
        let kept = try HistoryFixture(self)
        let plainCopy = kept.support.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.copyItem(at: folder, to: plainCopy)

        try fixture.turnOn(store)
        var database = try fixture.openDatabase()
        let sealedCopy = kept.support.appendingPathComponent("sealed", isDirectory: true)
        try FileManager.default.copyItem(at: folder, to: sealedCopy)
        XCTAssertTrue(HistoryFormat.isEncryptedDatabase(atPath: sealedCopy.appendingPathComponent("clippy.sqlite").path))

        func ruin(_ database: ClipDatabase) throws {
            try database.dbQueue.write { try $0.execute(sql: "DELETE FROM clips") }
            try FileManager.default.removeItem(at: fixture.mediaURL)
            try FileManager.default.createDirectory(at: fixture.mediaURL, withIntermediateDirectories: true)
        }
        func check(_ database: ClipDatabase, _ label: String) throws {
            XCTAssertEqual(try database.allClips().count, 33, label)
            XCTAssertEqual(try database.search(matching: "invoice", limit: 100).hits.count, 30, label)
            let image = try XCTUnwrap(try database.allClips().first { $0.contentKind == .image }, label)
            XCTAssertNotNil(NSImage(data: try database.media.data(for: try XCTUnwrap(image.mediaFilename))), label)
            XCTAssertNotNil(FlavorStore(directory: database.media.sidecarDirectory).restore(key: "t-flavored"), label)
        }
        func snapshot(_ url: URL) -> BackupSnapshot { BackupSnapshot(url: url, createdAt: Date(), databaseBytes: 0) }

        for (source, label) in [(sealedCopy, "encrypted into encrypted"), (plainCopy, "plain into encrypted")] {
            try ruin(database)
            try database.restoreBackup(snapshot(source), keyStore: store)
            try check(database, label)
            XCTAssertEqual(try fixture.readableFiles(), [], label)
        }
        try database.dbQueue.close()

        try fixture.turnOff(store)
        database = try fixture.openDatabase()
        for (source, label) in [(plainCopy, "plain into plain"), (sealedCopy, "encrypted into plain")] {
            try ruin(database)
            try database.restoreBackup(snapshot(source), keyStore: store)
            try check(database, label)
            XCTAssertFalse(try fixture.files().contains(where: ProtectedFile.isSealed), label)
        }
        // The backups themselves are only read.
        XCTAssertTrue(HistoryFormat.isEncryptedDatabase(atPath: sealedCopy.appendingPathComponent("clippy.sqlite").path))
        XCTAssertFalse(HistoryFormat.isEncryptedDatabase(atPath: plainCopy.appendingPathComponent("clippy.sqlite").path))
        XCTAssertThrowsError(try database.restoreBackup(snapshot(sealedCopy), keyStore: MemoryKeyStore())) {
            XCTAssertEqual($0 as? HistoryEncryptionError, .keyMissing)
        }
        try check(database, "a refused restore changes nothing")
        try database.dbQueue.close()
    }

    /// A copy of a backup on another Mac, where the Keychain has another key or none.
    func testABackupFromAnotherMacOpensWithItsRecoveryCode() throws {
        let origin = try HistoryFixture(self)
        try origin.fill(clips: 30, images: 2)
        let code = try origin.turnOn(store)
        let folder = try XCTUnwrap(HistoryConverter.backupFolders(in: origin.support).first)
        // One converted when encryption was turned on, and one made while it was on.
        let database = try origin.openDatabase()
        let made = try database.createBackup().url
        try database.dbQueue.close()
        HistoryEncryption.activate(nil)

        let away = try HistoryFixture(self)
        try away.fill(clips: 1, images: 0)
        for encrypted in [false, true] {
            let awayStore = MemoryKeyStore()
            if encrypted { try away.turnOn(awayStore) }
            let other = try away.openDatabase()
            for url in [folder, made] {
                let snapshot = BackupSnapshot(url: url, createdAt: Date(), databaseBytes: 0)
                try other.dbQueue.write { try $0.execute(sql: "DELETE FROM clips") }
                XCTAssertThrowsError(try other.restoreBackup(snapshot, keyStore: awayStore)) {
                    XCTAssertEqual($0 as? HistoryEncryptionError, encrypted ? .wrongKey : .keyMissing)
                }
                XCTAssertThrowsError(try other.restoreBackup(snapshot, recoveryCode: .random(), keyStore: awayStore)) {
                    XCTAssertEqual($0 as? HistoryEncryptionError, .wrongRecoveryCode)
                }
                XCTAssertEqual(try other.allClips().count, 0, "a refused restore changes nothing")
                try other.restoreBackup(snapshot, recoveryCode: code, keyStore: awayStore)
                XCTAssertEqual(try other.allClips().count, 33)
                let image = try XCTUnwrap(try other.allClips().first { $0.contentKind == .image }?.mediaFilename)
                XCTAssertNotNil(NSImage(data: try other.media.data(for: image)))
            }
            let copies = (try? FileManager.default.contentsOfDirectory(atPath: ProtectedFile.readableDirectory.path)) ?? []
            XCTAssertFalse(copies.contains { $0.hasPrefix("restore-") }, "the converted copy is removed again")
            if encrypted { XCTAssertEqual(try away.readableFiles(), []) }
            try other.dbQueue.close()
        }
    }

    /// The same work on the same 10,000 clips, plain and encrypted. The printed numbers are the result.
    func testSpeedComparedWithAPlainHistory() throws {
        let plain = try HistoryFixture(self)
        try plain.fill(clips: 10_000, images: 20)
        let encrypted = try plain.copy(self)
        let began = ContinuousClock.now
        try encrypted.turnOn(store)
        print("PERF turning on, 10,000 clips and a backup: \(Self.milliseconds(began)) ms")

        var best: [String: [String: Double]] = [:]
        // Alternating, so a busy runner slows both.
        for _ in 0..<3 {
            for (name, fixture) in [("plain", plain), ("encrypted", encrypted)] {
                HistoryEncryption.activate(name == "plain" ? nil : store.key)
                func measure(_ what: String, _ times: Int = 5, _ body: () throws -> Void) rethrows {
                    for _ in 0..<times {
                        let start = ContinuousClock.now
                        try body()
                        best[what, default: [:]][name] = min(best[what]?[name] ?? .infinity, Self.milliseconds(start))
                    }
                }
                var opened: ClipDatabase?
                try measure("open at launch", 1) { opened = try fixture.openDatabase() }
                let database = try XCTUnwrap(opened)
                try measure("first list of 300") {
                    _ = try database.dbQueue.read { try ClipWindowLoader().load($0, limit: 300, generation: database.contentGeneration) }
                }
                try measure("search, common word") { XCTAssertEqual(try database.search(matching: "invoice", limit: 300).hits.count, 300) }
                try measure("search, fragment") { _ = try database.search(matching: "nvoic", limit: 300) }
                try measure("search, nothing found") { _ = try database.search(matching: "zqxjv", limit: 300) }
                try measure("save a copied text", 20) {
                    var clip = makeTextClip("fresh \(UUID())")
                    try database.saveCapturedClip(&clip, cap: 20_000)
                }
                let photo = HistoryFixture.png(shade: 5)
                let name = try database.media.store(pngData: photo).mediaFilename
                try measure("read an image") { _ = try database.media.data(for: name) }
                try database.dbQueue.close()
            }
        }
        for (what, times) in best.sorted(by: { $0.key < $1.key }) {
            let (one, other) = (times["plain"] ?? 0, times["encrypted"] ?? 0)
            print("PERF \(what): plain \(String(format: "%.2f", one)) ms, encrypted \(String(format: "%.2f", other)) ms")
            // A frame at 60 Hz: more than that would be felt.
            if what != "open at launch" { XCTAssertLessThan(other - one, 16.7 * 2, what) }
        }
    }

    private static func milliseconds(_ start: ContinuousClock.Instant) -> Double {
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }
}
