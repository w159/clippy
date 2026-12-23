import Foundation
import ImageIO

/// Reads and writes the files that hold clip content. While the history is encrypted, writes
/// are sealed; reads work on sealed and plain files alike, so callers need not know which it is.
enum ProtectedFile {
    /// True when the file on disk is sealed. Reads the first bytes only.
    static func isSealed(_ url: URL) -> Bool { (try? checkSealed(url)) ?? false }

    /// `isSealed` for callers that must not take an unreadable file for a plain one.
    static func checkSealed(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: HistoryCipher.magic.count) == HistoryCipher.magic
    }

    static func read(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard HistoryCipher.isSealed(data) else { return data }
        guard let cipher = HistoryEncryption.opener else { throw HistoryEncryptionError.keyMissing }
        return try cipher.open(data)
    }

    static func write(_ data: Data, to url: URL) throws {
        // Never replaces a sealed file whose content is out of reach: whoever writes here read
        // nothing from it and would throw away what it holds.
        if isSealed(url) { _ = try read(url) }
        let stored = try HistoryEncryption.sealer?.seal(data) ?? data
        try stored.write(to: url, options: .atomic)
    }

    static func diskSize(_ path: String) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value
    }

    /// Size of the content, without what sealing adds.
    static func contentSize(_ url: URL) -> Int64? {
        guard let size = diskSize(url.path) else { return nil }
        return isSealed(url) ? max(0, size - Int64(HistoryCipher.overhead)) : size
    }

    /// An ImageIO source for an image file. A plain file is opened by URL, so ImageIO reads
    /// only what it needs; a sealed one has to be opened whole first.
    static func imageSource(_ url: URL) -> CGImageSource? {
        guard isSealed(url) else { return CGImageSourceCreateWithURL(url as CFURL, nil) }
        return (try? read(url)).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
    }

    // MARK: - Copies for other apps

    /// Readable copies handed to other apps (drag, share, paste, MCP).
    static let readableDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClippyReadable", isDirectory: true)

    /// A URL another app can read: the file itself when it is plain, otherwise a readable copy,
    /// private to this user, that Clippy removes when it quits and when it next starts.
    static func readableURL(_ url: URL) throws -> URL {
        guard isSealed(url) else { return url }
        let copy = readableDirectory.appendingPathComponent(url.lastPathComponent)
        // Names are content hashes, so an existing copy of the right size is this content.
        if let size = diskSize(copy.path), size == contentSize(url) { return copy }
        try FileManager.default.createDirectory(at: readableDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try read(url).write(to: copy, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        return copy
    }

    /// Copies `source` to `target` as a plain file.
    static func copyReadable(_ source: URL, to target: URL) throws {
        if isSealed(source) {
            try read(source).write(to: target, options: .withoutOverwriting)
        } else {
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    static func removeReadableCopies() {
        try? FileManager.default.removeItem(at: readableDirectory)
    }
}
