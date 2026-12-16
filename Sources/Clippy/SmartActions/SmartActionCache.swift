import Foundation

/// Detected actions per clip content, so moving back to a clip shows its actions at once and
/// detection (NSDataDetector, Vision) runs once per clip. Thread-safe; bounded to `capacity` entries.
final class SmartActionCache: @unchecked Sendable {
    static let shared = SmartActionCache()

    /// Identifies one clip's content: the row id plus a cheap stamp of what detection reads.
    struct Key: Hashable, Sendable {
        let clipID: Int64?
        let textStamp: Int
        let media: String?

        init(clip: Clip) {
            clipID = clip.id
            textStamp = Self.stamp(clip.contentText)
            media = clip.mediaFilename
        }

        /// Length plus the first and last 256 bytes. The key is built in the inspector's body on every
        /// cursor move, so hashing a whole long clip there would cost the main thread per arrow press.
        static func stamp(_ text: String) -> Int {
            let bytes = text.utf8
            var hasher = Hasher()
            hasher.combine(bytes.count)
            if bytes.count <= 512 {
                for byte in bytes { hasher.combine(byte) }
            } else {
                for byte in bytes.prefix(256) { hasher.combine(byte) }
                for byte in bytes.suffix(256) { hasher.combine(byte) }
            }
            return hasher.finalize()
        }
    }

    let capacity: Int
    private let lock = NSLock()
    private var entries: [Key: [SmartAction]] = [:]
    /// Insertion order, oldest first, for eviction.
    private var order: [Key] = []

    init(capacity: Int = 128) { self.capacity = max(1, capacity) }

    func actions(for key: Key) -> [SmartAction]? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func store(_ actions: [SmartAction], for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        if entries.updateValue(actions, forKey: key) == nil { order.append(key) }
        while order.count > capacity {
            entries.removeValue(forKey: order.removeFirst())
        }
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    /// Detects the actions for `clip` (text through `SmartActionDetector`, images through `QRCodeReader`).
    /// Blocking: call off the main thread. Sensitive clips and file clips have none.
    static func detect(clip: Clip, imageURL: URL?, sensitive: Bool, now: Date = Date()) -> [SmartAction] {
        guard !sensitive else { return [] }
        switch clip.contentKind {
        case .text: return SmartActionDetector.actions(for: clip.contentText, now: now)
        case .image:
            guard let imageURL else { return [] }
            return QRCodeReader.actions(for: QRCodeReader.payloads(inImageAt: imageURL))
        case .file: return []
        }
    }
}
