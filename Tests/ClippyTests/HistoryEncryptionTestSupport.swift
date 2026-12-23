import ClippyCLICore
import CryptoKit
import GRDB
import XCTest
@testable import Clippy

/// A key store in memory, which can also refuse like a locked Keychain.
final class MemoryKeyStore: HistoryKeyStore, @unchecked Sendable {
    var key: HistoryKey?
    var refusal: HistoryEncryptionError?

    init(_ key: HistoryKey? = nil) { self.key = key }

    func read() throws -> HistoryKey? {
        if let refusal { throw refusal }
        return key
    }

    func save(_ key: HistoryKey) throws {
        if let refusal { throw refusal }
        self.key = key
    }
}

/// A whole support folder with one of everything Clippy saves, and ways to compare two states of it.
struct HistoryFixture {
    /// Text that is in every kind of file of the fixture; an encrypted folder must not contain it.
    static let marker = "zebra-marker"

    let support: URL
    var databaseURL: URL { support.appendingPathComponent("clippy.sqlite") }
    var mediaURL: URL { support.appendingPathComponent("media", isDirectory: true) }
    var draftsURL: URL { support.appendingPathComponent("EditorDrafts.json") }

    /// An empty folder. Its path is short because the bridge's socket has to fit in 103 bytes.
    init(_ testCase: XCTestCase) throws {
        support = URL(fileURLWithPath: "/private/tmp/clippy-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let folder = support
        testCase.addTeardownBlock {
            HistoryEncryption.activate(nil)
            ProtectedFile.removeReadableCopies()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    init(existing support: URL) { self.support = support }

    func openDatabase() throws -> ClipDatabase { try ClipDatabase(databaseURL: databaseURL, mediaDirectory: mediaURL) }

    static func png(shade: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8,
                                   samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<40 {
            for y in 0..<30 {
                rep.setColor(NSColor(deviceRed: CGFloat((x &* 7 &+ shade) % 256) / 255, green: CGFloat(y) / 30,
                                     blue: CGFloat(shade % 97) / 97, alpha: 1), atX: x, y: y)
            }
        }
        return rep.representation(using: .png, properties: [:])!
    }

    /// Clips of every kind with categories, titles, recognized text, paste flavors, sensitive
    /// flags, drafts, an assistant conversation and a backup. Always plain, also while a test
    /// has encryption active for another folder.
    func fill(clips: Int = 300, images: Int = 4) throws {
        let active = HistoryEncryption.key
        HistoryEncryption.activate(nil)
        defer { HistoryEncryption.activate(active) }
        let database = try openDatabase()
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        try database.dbQueue.write { db in
            for index in 0..<clips {
                var clip = makeTextClip("clip \(index) \(Self.marker) caf\u{E9} \u{1F600} line\nnumber\(index % 7) "
                                        + String(repeating: "invoice \(index % 13) ", count: 20),
                                        createdAt: start.addingTimeInterval(Double(index)))
                clip.contentRTF = Data("{\\rtf1 \(Self.marker) \(index)}".utf8) + Data([0, 0xFF, UInt8(index % 256)])
                if index % 3 == 0 { clip.contentHTML = Data("<b>\(Self.marker) \(index)</b>".utf8) }
                if index % 10 == 0 { clip.userTitle = "Title \(index)" }
                try clip.insert(db)
            }
        }
        for index in 0..<images {
            var clip = makeImageClip(try database.media.store(pngData: Self.png(shade: index)),
                                     createdAt: start.addingTimeInterval(Double(clips + index)))
            clip.ocrText = "\(Self.marker) seen in picture \(index)"
            try database.dbQueue.write { try clip.insert($0) }
        }
        let source = support.appendingPathComponent("source.txt")
        try Data("\(Self.marker) stored file".utf8).write(to: source)
        let stored = try database.media.storeFile(at: source)
        try FileManager.default.removeItem(at: source)
        var file = makeTextClip("source.txt", createdAt: start.addingTimeInterval(Double(clips + images)))
        file.contentKind = .file
        file.mediaFilename = stored.mediaFilename
        file.byteSize = stored.byteSize
        file.filePath = "/tmp/source.txt"
        try database.dbQueue.write { try file.insert($0) }

        let category = try XCTUnwrap(try database.createCategory(named: "Kept", colorHex: "#007AFF", iconKind: .symbol, iconValue: "tag").id)
        for id in stride(from: 1, through: min(clips, 100), by: 7) { try database.setClip(Int64(id), inCategory: category, true) }

        let flavors = FlavorStore(directory: database.media.sidecarDirectory)
        try flavors.write(PasteboardSnapshot(items: [.init(string: nil, flavors: [
            .init(type: "public.url", data: Data("https://example.com/\(Self.marker)".utf8)),
        ])]), key: "t-flavored")
        SensitiveFlagStore(directory: database.media.sidecarDirectory).setOverride(key: "t-secret", isSensitive: true)
        EditorDraftStore(fileURL: draftsURL).save(EditorDraft(clipID: 1, text: "\(Self.marker) draft", title: "", baseText: "", savedAt: start))
        try Data("[{\"text\":\"\(Self.marker)\"}]".utf8).write(to: support.appendingPathComponent("assistant-conversation.json"))
        try database.createBackup(now: start)
        try database.dbQueue.close()
    }

    // MARK: - Comparing

    /// Everything the folder holds, readable form: each table's rows and each file's content, hashed.
    func contents(key: HistoryKey?) throws -> [String: String] {
        var found: [String: String] = [:]
        for url in try files() {
            let name = String(url.path.dropFirst(support.path.count + 1))
            if name.hasSuffix("-wal") || name.hasSuffix("-shm") || url.lastPathComponent == HistoryEncryption.stateFileName { continue }
            if url.lastPathComponent == "clippy.sqlite" {
                for (table, digest) in try Self.tables(of: url, key: key) { found["\(name)#\(table)"] = digest }
            } else {
                var data = try Data(contentsOf: url)
                if HistoryCipher.isSealed(data) { data = try HistoryCipher(key: XCTUnwrap(key)).open(data) }
                found[name] = Self.hash(data)
            }
        }
        return found
    }

    private static func tables(of url: URL, key: HistoryKey?) throws -> [String: String] {
        let encrypted = HistoryFormat.isEncryptedDatabase(atPath: url.path)
        let queue = try DatabaseQueue(path: url.path, configuration: ClipDatabase.makeConfiguration(key: encrypted ? XCTUnwrap(key) : nil))
        defer { try? queue.close() }
        return try queue.read { db in
            var digests: [String: String] = [:]
            for name in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") {
                var hasher = SHA256()
                let rows = try Row.fetchCursor(db, sql: "SELECT * FROM \(name.quotedDatabaseIdentifier)")
                while let row = try rows.next() {
                    for (column, value) in row {
                        hasher.update(data: Data("\(column)=".utf8))
                        switch value.storage {
                        case .null: hasher.update(data: Data("null".utf8))
                        case .int64(let number): hasher.update(data: Data("i\(number)".utf8))
                        case .double(let number): hasher.update(data: Data("d\(number)".utf8))
                        case .string(let text): hasher.update(data: Data("s\(text)".utf8))
                        case .blob(let data): hasher.update(data: data)
                        }
                    }
                }
                digests[name] = hasher.finalize().description
            }
            digests["schema"] = hash(Data(try String.fetchAll(
                db, sql: "SELECT coalesce(sql, name) FROM sqlite_master ORDER BY name").joined(separator: "\n").utf8))
            digests["search"] = try String.fetchAll(
                db, sql: "SELECT rowid FROM clips_fts WHERE clips_fts MATCH 'invoice OR picture' ORDER BY rowid").joined(separator: ",")
            digests["version"] = try String(Int.fetchOne(db, sql: "PRAGMA user_version") ?? -1)
            return digests
        }
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).description }

    func files() throws -> [URL] {
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: support, includingPropertiesForKeys: [.isRegularFileKey]))
        return walker.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    /// Files whose raw bytes give something away: clip text, a plain SQLite header or a PNG header.
    func readableFiles() throws -> [String] {
        let signs = [Data(Self.marker.utf8), Data("SQLite format 3".utf8), Data([0x89, 0x50, 0x4E, 0x47])]
        return try files().filter { url in
            let data = try Data(contentsOf: url)
            return signs.contains { data.range(of: $0) != nil }
        }.map(\.lastPathComponent)
    }

    /// Leftovers of a conversion.
    func leftovers() throws -> [String] {
        try files().map(\.lastPathComponent).filter { $0.contains(".converting") || $0.contains(".original") || $0.contains("-journal") || $0.contains("-mj") }
    }

    /// A second folder with the same files.
    func copy(_ testCase: XCTestCase) throws -> HistoryFixture {
        let other = try HistoryFixture(testCase)
        try FileManager.default.removeItem(at: other.support)
        try FileManager.default.copyItem(at: support, to: other.support)
        return other
    }

    // MARK: - Turning on and off as the app does

    var phase: HistoryEncryption.State.Phase? { (try? HistoryEncryption.loadState(in: support))?.phase }

    /// Asks for encryption and runs the launch step.
    @discardableResult
    func turnOn(_ store: MemoryKeyStore, code: RecoveryCode = .random()) throws -> RecoveryCode {
        try HistoryEncryption.requestTurnOn(recoveryCode: code, in: support, keyStore: store)
        try HistoryEncryption.prepare(support: support, keyStore: store)
        return code
    }

    func turnOff(_ store: MemoryKeyStore) throws {
        try HistoryEncryption.requestTurnOff(in: support)
        try HistoryEncryption.prepare(support: support, keyStore: store)
    }
}
