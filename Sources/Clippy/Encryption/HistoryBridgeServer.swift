import ClippyCLICore
import Darwin
import Foundation
import GRDB
import os

/// Whether the command line tool and the MCP server may use an encrypted history.
enum HistoryBridgePreference {
    static let key = "security.historyBridge.enabled"

    /// On by default, so turning encryption on does not quietly break either of them.
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

/// Answers the command line tool and the MCP server while the history is encrypted
/// (protocol: `HistoryBridge`).
///
/// Each client gets its own SQLite connection, as if it had opened the file itself: its
/// transactions, locks and the app's external-change detection work exactly as they do with
/// a plain database. The key never leaves the app.
///
/// Who can connect: programs running as the same user. That is no weaker than the plain file
/// was, and the switch in Settings closes it altogether.
///
/// `@unchecked Sendable`: mutable state is only touched under `state`'s lock.
final class HistoryBridgeServer: @unchecked Sendable {
    private struct State {
        var listener: DispatchSourceRead?
        var clients: Set<Int32> = []
    }

    static let maxClients = 16
    /// A client that opened a write transaction and went quiet must not block the app for long:
    /// shorter than the 5 seconds the app itself waits for a lock.
    static let transactionIdleSeconds = 2
    static let idleSeconds = 60

    private let database: ClipDatabase
    private let key: HistoryKey
    private let socketURL: URL
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let acceptQueue = DispatchQueue(label: "com.bytesavvy.clippy.history-bridge", qos: .userInitiated)

    init(database: ClipDatabase, key: HistoryKey) {
        self.database = database
        self.key = key
        socketURL = HistoryBridge.socketURL(supportDirectory: database.databaseURL.deletingLastPathComponent())
    }

    deinit { stop() }

    func start() throws {
        guard let address = HistoryBridge.address(forPath: socketURL.path) else { throw POSIXError(.ENAMETOOLONG) }
        stop()
        unlink(socketURL.path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Self.lastError() }
        guard HistoryBridge.withSocketAddress(address, { bind(descriptor, $0, $1) }) == 0,
              chmod(socketURL.path, 0o600) == 0, listen(descriptor, 8) == 0 else {
            let error = Self.lastError()
            close(descriptor)
            throw error
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: acceptQueue)
        source.setEventHandler { [weak self] in self?.accept(on: descriptor) }
        source.setCancelHandler { close(descriptor) }
        state.withLockUnchecked { $0.listener = source }
        source.resume()
    }

    func stop() {
        let (listener, clients) = state.withLockUnchecked { state in
            defer { state.listener = nil }
            return (state.listener, state.clients)
        }
        guard let listener else { return }
        listener.cancel()
        // Wakes the client threads out of their blocking reads; each closes its own socket.
        clients.forEach { shutdown($0, SHUT_RDWR) }
        unlink(socketURL.path)
    }

    private static func lastError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private func accept(on listener: Int32) {
        let descriptor = Darwin.accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var user = uid_t.max
        var group = gid_t.max
        let admitted = getpeereid(descriptor, &user, &group) == 0 && user == getuid()
            && state.withLockUnchecked { state in
                guard state.listener != nil, state.clients.count < Self.maxClients else { return false }
                state.clients.insert(descriptor)
                return true
            }
        guard admitted else {
            close(descriptor)
            return
        }
        // A thread, not a queue: it spends its life in blocking reads.
        let thread = Thread { [weak self] in self?.serve(descriptor) }
        thread.name = "Clippy history bridge"
        thread.stackSize = 1 << 20
        thread.start()
    }

    private func serve(_ descriptor: Int32) {
        let connection = HistoryBridgeConnection(descriptor: descriptor)
        defer {
            state.withLockUnchecked { _ = $0.clients.remove(descriptor) }
            connection.close()
        }
        let session = HistoryBridgeSession(database: database, key: key)
        // Closing the session's SQLite connection rolls back whatever it left open.
        defer { session.close() }
        while true {
            connection.setTimeout(seconds: session.isInTransaction ? Self.transactionIdleSeconds : Self.idleSeconds)
            guard let line = connection.readLine(limit: HistoryBridge.maxRequestBytes) else { return }
            let reply = session.answer(line)
            guard let data = HistoryBridge.encode(reply), connection.write(data) else { return }
        }
    }
}

/// One client's conversation. Used from that client's thread only.
final class HistoryBridgeSession {
    private struct Refusal: Error { let message: String }

    private let database: ClipDatabase
    private let key: HistoryKey
    private var queue: DatabaseQueue?
    private(set) var isInTransaction = false

    init(database: ClipDatabase, key: HistoryKey) {
        self.database = database
        self.key = key
    }

    func close() {
        try? queue?.close()
        queue = nil
    }

    func answer(_ line: Data) -> [String: Any] {
        guard let request = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let operation = request["op"] as? String else { return Self.refusal("malformed request") }
        do {
            switch operation {
            case "hello": return ["ok": true, "version": HistoryBridge.version]
            case "query": return try query(request)
            case "flags": return ["ok": true, "flags": try sensitiveFlags().map { $0 as Any } ?? NSNull()]
            case "media": return ["ok": true, "path": try readableMedia(request["name"] as? String ?? "")]
            default: return Self.refusal("unknown operation")
            }
        } catch let refusal as Refusal {
            return Self.refusal(refusal.message)
        } catch let error as DatabaseError {
            // Without the SQL's arguments: GRDB's full description can hold clip text.
            return Self.refusal(error.message ?? "database error \(error.resultCode)")
        } catch {
            return Self.refusal("\(type(of: error))")
        }
    }

    private static func refusal(_ message: String) -> [String: Any] { ["ok": false, "error": message] }

    // MARK: - SQL

    /// The statements the helpers use. Anything that could change the file's key, attach another
    /// file or reconfigure the connection is not among them.
    static func isAllowed(_ sql: String) -> Bool {
        // SQLCipher's own functions can copy the whole database elsewhere.
        guard sql.range(of: "sqlcipher", options: .caseInsensitive) == nil else { return false }
        let words = sql.split(maxSplits: 2, whereSeparator: \.isWhitespace).map { $0.uppercased() }
        switch words.first {
        case "SELECT", "INSERT", "UPDATE", "DELETE", "BEGIN", "COMMIT", "ROLLBACK": return true
        case "PRAGMA": return words.count > 1 && words[1].hasPrefix("TABLE_INFO(")
        default: return false
        }
    }

    private func openQueue() throws -> DatabaseQueue {
        if let queue { return queue }
        var config = ClipDatabase.makeConfiguration(key: key)
        // A client's BEGIN and COMMIT arrive as separate requests.
        config.allowsUnsafeTransactions = true
        let opened = try DatabaseQueue(path: database.databaseURL.path, configuration: config)
        queue = opened
        return opened
    }

    private func query(_ request: [String: Any]) throws -> [String: Any] {
        guard let sql = request["sql"] as? String, Self.isAllowed(sql) else { throw Refusal(message: "statement not allowed") }
        let arguments = try (request["args"] as? [Any] ?? []).map { argument -> (any DatabaseValueConvertible)? in
            guard let value = SQLValue(json: argument) else { throw Refusal(message: "unsupported argument") }
            switch value {
            case .null: return nil
            case .integer(let number): return number
            case .real(let number): return number
            case .text(let text): return text
            }
        }
        return try openQueue().writeWithoutTransaction { db -> [String: Any] in
            defer { isInTransaction = db.isInsideTransaction }
            // Refuses a second statement hidden behind the first.
            let statement = try db.makeStatement(sql: sql)
            let bound = StatementArguments(arguments)
            guard statement.columnCount > 0 else {
                try statement.execute(arguments: bound)
                return ["ok": true, "rows": [[String: Any]](), "changes": db.changesCount, "lastID": db.lastInsertedRowID]
            }
            let rows = try Row.fetchAll(statement, arguments: bound).map { row in
                Dictionary(row.map { ($0, Self.json($1)) }, uniquingKeysWith: { first, _ in first })
            }
            return ["ok": true, "rows": rows, "changes": 0, "lastID": 0]
        }
    }

    private static func json(_ value: DatabaseValue) -> Any {
        switch value.storage {
        case .null, .blob: return NSNull()
        case .int64(let number): return NSNumber(value: number)
        case .double(let number): return number.isFinite ? NSNumber(value: number) : NSNull()
        case .string(let text): return text
        }
    }

    // MARK: - Files

    private func sensitiveFlags() throws -> String? {
        let url = database.media.sidecarDirectory.appendingPathComponent(SensitiveFlagStore.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return String(decoding: try ProtectedFile.read(url), as: UTF8.self)
    }

    private func readableMedia(_ name: String) throws -> String {
        guard !name.isEmpty, name != MediaStore.sidecarDirectoryName, !name.hasPrefix("."), !name.contains("/"),
              let url = database.media.readableURL(for: name) else { throw Refusal(message: "no such file") }
        return url.path
    }
}
