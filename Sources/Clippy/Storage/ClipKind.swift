import SwiftUI

/// Cheap fingerprint of a clip's text: UTF-8 byte count plus a hash of the bytes. Text up to
/// `fullLimit` bytes is hashed whole, so an in-place edit of it can never reuse a stale entry;
/// longer text hashes its first and last `edge` bytes (only an edit that keeps the length and both
/// ends can collide). Costs at most 512 bytes per call instead of the whole clip, which matters
/// because the list asks per row per body pass.
struct ClipTextSignature: Hashable, Sendable {
    let byteCount: Int
    let sample: Int

    private static let fullLimit = 512
    private static let edge = 256

    init(_ text: String) {
        let utf8 = text.utf8
        let count = utf8.count
        var hasher = Hasher()
        let hashed: Void? = utf8.withContiguousStorageIfAvailable { buffer in
            if buffer.count <= ClipTextSignature.fullLimit {
                hasher.combine(bytes: UnsafeRawBufferPointer(buffer))
            } else {
                hasher.combine(bytes: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: buffer[0..<ClipTextSignature.edge])))
                hasher.combine(bytes: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: buffer[(buffer.count - ClipTextSignature.edge)...])))
            }
        }
        if hashed == nil {
            // Non-contiguous (bridged) storage: the same bytes, one at a time.
            if count <= ClipTextSignature.fullLimit {
                for byte in utf8 { hasher.combine(byte) }
            } else {
                for byte in utf8.prefix(ClipTextSignature.edge) { hasher.combine(byte) }
                for byte in utf8.suffix(ClipTextSignature.edge) { hasher.combine(byte) }
            }
        }
        self.byteCount = count
        self.sample = hasher.finalize()
    }

    /// String form for `NSCache` keys.
    var cacheKey: String { "\(byteCount)-\(sample)" }
}

/// Lightweight content classification for badges, per-kind tinting, and the
/// color swatch on copied color values. Detection is plain string checks,
/// no regex, so it is cheap enough to run during list rendering.
enum ClipKind: Equatable {
    case link
    case email
    case colorValue(Color)
    case filePath
    case file
    case image
    case text

    /// Characters examined before giving up on classification.
    private static let detectionWindow = 4096

    static func detect(_ rawText: String) -> ClipKind {
        // Prefix before trimming (CAP-07): a multi-megabyte clip must not be
        // copied and trimmed in full just to learn it is too long to classify.
        // 4096 characters is twice the classification limit, leaving room for
        // surrounding whitespace on a value that is itself short enough.
        let window = rawText.drop(while: \.isWhitespace).prefix(detectionWindow)
        guard window.count < detectionWindow else { return .text }
        let text = window.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 2048 else { return .text }

        let isSingleToken = !text.contains(where: \.isWhitespace)

        if isSingleToken, let color = Self.parseHexColor(text) {
            return .colorValue(color)
        }
        if isSingleToken,
           text.lowercased().hasPrefix("http://")
            || text.lowercased().hasPrefix("https://")
            || text.lowercased().hasPrefix("www.")
        {
            return .link
        }
        if isSingleToken, text.contains("@"), !text.hasPrefix("@"),
           let atIndex = text.firstIndex(of: "@"),
           text[text.index(after: atIndex)...].contains(".")
        {
            return .email
        }
        if isSingleToken, text.hasPrefix("/") || text.hasPrefix("~/"),
           text.dropFirst().contains("/")
        {
            return .filePath
        }
        return .text
    }

    /// `detect(_:)` memoized by the text's `ClipTextSignature` (PERF: rows asked on every parent body
    /// pass). The key is the whole text for short clips, so an edit cannot return a stale kind.
    static func cachedDetect(_ rawText: String) -> ClipKind {
        let key = ClipTextSignature(rawText).cacheKey as NSString
        if let hit = kindMemo.object(forKey: key) { return hit.value }
        let kind = detect(rawText)
        kindMemo.setObject(KindBox(kind), forKey: key)
        return kind
    }

    private final class KindBox {
        let value: ClipKind
        init(_ value: ClipKind) { self.value = value }
    }

    /// NSCache is thread-safe (`Clip.kind` is also read off the main thread by search matching) and
    /// evicts under memory pressure, so the wrapper is Sendable.
    private final class KindMemo: @unchecked Sendable {
        private let storage: NSCache<NSString, KindBox> = {
            let cache = NSCache<NSString, KindBox>()
            cache.countLimit = 2000
            return cache
        }()

        func object(forKey key: NSString) -> KindBox? { storage.object(forKey: key) }
        func setObject(_ value: KindBox, forKey key: NSString) { storage.setObject(value, forKey: key) }
    }

    private static let kindMemo = KindMemo()

    var iconName: String {
        switch self {
        case .link: return "globe"
        case .email: return "envelope"
        case .colorValue: return "paintpalette"
        case .filePath: return "folder"
        case .file: return "doc"
        case .image: return "photo"
        case .text: return "text.alignleft"
        }
    }

    var label: String {
        switch self {
        case .link: return "Link"
        case .email: return "Email"
        case .colorValue: return "Color"
        case .filePath: return "File path"
        case .file: return "File"
        case .image: return "Image"
        case .text: return "Text"
        }
    }

    var tint: Color {
        switch self {
        case .link: return Color(nsColor: .systemBlue)
        case .email: return Color(nsColor: .systemTeal)
        case .colorValue(let color): return color
        case .filePath: return Color(nsColor: .systemBrown)
        case .file: return Color(nsColor: .systemOrange)
        case .image: return Color(nsColor: .systemPurple)
        case .text: return Color(nsColor: .systemGray)
        }
    }

    // MARK: - Color parsing

    /// #RGB, #RRGGBB, or #RRGGBBAA. Delegates to the shared `parseHexColor`
    /// free function; keeps the stricter `#`-required contract for clip detection.
    static func parseHexColor(_ text: String) -> Color? {
        guard text.hasPrefix("#") else { return nil }
        return Clippy.parseHexColor(text)
    }
}

extension Clip {
    var kind: ClipKind {
        switch contentKind {
        case .image: return .image
        case .file: return .file
        // Memoized: detection used to rerun for every row on every cursor move.
        case .text: return ClipKind.cachedDetect(contentText)
        }
    }

    /// True for real image clips, and for file clips that were detected as
    /// images during capture (see `ClipboardMonitor.isImageFile`) and so carry
    /// a `thumbFilename`. Drives the image-preview rendering and "Extract
    /// Text" (OCR) eligibility for both shapes without changing `contentKind`,
    /// which stays `.file` so paste/move/reveal-in-Finder behavior is unaffected.
    var isImageLike: Bool {
        contentKind == .image || (contentKind == .file && thumbFilename != nil)
    }
}
