import Darwin
import Foundation

/// The private channel between Clippy and its own helpers (the command line tool and the
/// MCP server) while the history is encrypted.
///
/// The helpers cannot open an encrypted database, and they never get the key. They connect
/// to a Unix socket in Clippy's support folder and ask the running app instead. Each message
/// is one line of JSON:
///
///     {"op":"hello"}                                -> {"ok":true,"version":1}
///     {"op":"query","sql":"SELECT ...","args":[1]}  -> {"ok":true,"rows":[{...}],"changes":0,"lastID":0}
///     {"op":"flags"}                                -> {"ok":true,"flags":"{...}"}  (the sensitive-flag file)
///     {"op":"media","name":"<file>"}                -> {"ok":true,"path":"/..."}    (a readable copy)
///
/// A refusal is `{"ok":false,"error":"..."}`.
public enum HistoryBridge {
    public static let version = 1
    public static let socketName = "bridge.sock"
    /// Longest request the app accepts. Replies have no limit: they hold what was asked for.
    public static let maxRequestBytes = 64 * 1024 * 1024

    public static func socketURL(supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent(socketName)
    }

    /// A `sockaddr_un` for `path`, or nil when the path does not fit in one.
    public static func address(forPath path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    /// Calls `body` with the generic socket address `bind` and `connect` take.
    public static func withSocketAddress<Result>(
        _ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) -> Result {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Encodes one message, newline included.
    public static func encode(_ message: [String: Any]) -> Data? {
        // JSONSerialization escapes newlines inside strings, so the only raw one is the terminator.
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        data.append(0x0A)
        return data
    }
}

public enum HistoryBridgeError: Error, Equatable {
    /// Clippy is not running, or access for other tools is switched off in Settings.
    case unavailable
    /// The app answered, and refused or failed the request.
    case refused(String)
    case malformedReply
}

/// Blocking line-based reads and whole writes over a connected socket.
public final class HistoryBridgeConnection {
    private let descriptor: Int32
    private var pending = Data()

    public init(descriptor: Int32) {
        self.descriptor = descriptor
        // A peer that went away must surface as an error, not kill the process with SIGPIPE.
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Bounds how long one read or write may block.
    public func setTimeout(seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, size)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, size)
    }

    /// The next message, or nil when the peer closed, timed out or sent more than `limit` bytes.
    public func readLine(limit: Int = .max) -> Data? {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        var searched = 0
        while true {
            if let newline = pending[(pending.startIndex + searched)...].firstIndex(of: 0x0A) {
                let line = Data(pending[pending.startIndex..<newline])
                pending = Data(pending[pending.index(after: newline)...])
                return line
            }
            searched = pending.count
            guard pending.count < limit else { return nil }
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            pending.append(contentsOf: chunk[0..<count])
        }
    }

    public func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }

    public func close() { Darwin.close(descriptor) }
}

/// The helper's side of the bridge.
public final class HistoryBridgeClient: SQLRowSource {
    private let connection: HistoryBridgeConnection

    public init(supportDirectory: URL, timeoutSeconds: Int = 15) throws {
        let path = HistoryBridge.socketURL(supportDirectory: supportDirectory).path
        guard let address = HistoryBridge.address(forPath: path) else { throw HistoryBridgeError.unavailable }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw HistoryBridgeError.unavailable }
        let status = HistoryBridge.withSocketAddress(address) { connect(descriptor, $0, $1) }
        guard status == 0 else {
            Darwin.close(descriptor)
            throw HistoryBridgeError.unavailable
        }
        connection = HistoryBridgeConnection(descriptor: descriptor)
        connection.setTimeout(seconds: timeoutSeconds)
        _ = try request(["op": "hello"])
    }

    deinit { connection.close() }

    /// Sends one request and returns the reply when it is `ok`.
    public func request(_ message: [String: Any]) throws -> [String: Any] {
        guard let data = HistoryBridge.encode(message) else { throw HistoryBridgeError.malformedReply }
        // A closed socket here means Clippy quit, or never let this process in.
        guard connection.write(data), let line = connection.readLine() else { throw HistoryBridgeError.unavailable }
        guard let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw HistoryBridgeError.malformedReply
        }
        guard reply["ok"] as? Bool == true else {
            throw HistoryBridgeError.refused(reply["error"] as? String ?? "unknown error")
        }
        return reply
    }

    public func rows(_ sql: String, _ arguments: [SQLValue]) throws -> [SQLRow] {
        let reply = try request(["op": "query", "sql": sql, "args": arguments.map(\.json)])
        guard let rows = reply["rows"] as? [[String: Any]] else { throw HistoryBridgeError.malformedReply }
        return rows.map { $0.mapValues { SQLValue(json: $0) ?? .null } }
    }

    /// The sensitive-flag file's contents; nil when nothing was ever flagged.
    public func sensitiveFlags() throws -> SensitiveFlags {
        guard let text = try request(["op": "flags"])["flags"] as? String else { return SensitiveFlags() }
        return SensitiveFlags.parse(Data(text.utf8))
    }
}
