import Foundation

/// One SQLite value, as the command line tool and the history bridge pass it around.
/// Blobs are not carried: no caller reads clip RTF or HTML, so a blob column arrives as `.null`.
public enum SQLValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    /// The value as `JSONSerialization` takes it.
    public var json: Any {
        switch self {
        case .null: return NSNull()
        case .integer(let value): return NSNumber(value: value)
        case .real(let value): return NSNumber(value: value)
        case .text(let value): return value
        }
    }

    /// Reads a value `JSONSerialization` produced; nil for anything SQLite cannot bind here.
    public init?(json: Any) {
        switch json {
        case is NSNull: self = .null
        case let value as String: self = .text(value)
        case let value as NSNumber:
            // A JavaScript client sends every number as a double, so a whole number is an integer.
            let double = value.doubleValue
            if CFNumberIsFloatType(value), double.rounded() != double || abs(double) > 9_007_199_254_740_992 {
                self = .real(double)
            } else {
                self = .integer(value.int64Value)
            }
        default: return nil
        }
    }

    public var string: String? { if case .text(let value) = self { return value } else { return nil } }

    public var int64: Int64? {
        switch self {
        case .integer(let value): return value
        case .real(let value): return Int64(exactly: value)
        default: return nil
        }
    }
}

/// A result row, by column name.
public typealias SQLRow = [String: SQLValue]

/// Anything that can answer a read query about the clip history.
public protocol SQLRowSource {
    func rows(_ sql: String, _ arguments: [SQLValue]) throws -> [SQLRow]
}

/// Tells a plain Clippy database from an encrypted one by its first bytes.
public enum HistoryFormat {
    private static let plainHeader = Data("SQLite format 3\0".utf8)

    /// True when the file exists, has content and does not start with SQLite's own header.
    /// SQLCipher encrypts the first page too, so an encrypted file never has that header.
    public static func isEncryptedDatabase(atPath path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: plainHeader.count), !head.isEmpty else { return false }
        return head != plainHeader
    }

    /// GRDB's text format for dates: `yyyy-MM-dd HH:mm:ss.SSS`, UTC.
    public static func date(from text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
