import SwiftUI

/// Everything a card or row needs, precomputed as a plain value (LAY-12), so
/// views never reach into stores or settings singletons and never see masked
/// content in accessibility text.
struct ClipCardModel: Equatable {
    /// Database id, nil for unsaved clips.
    let clipID: Int64?
    /// Title shown in the header (user title, else source app).
    let title: String
    /// Source app name for the metadata row, if known.
    let sourceApp: String?
    /// Human kind label ("Link", "Image", ...).
    let kindLabel: String
    /// Selection state. The list passes false: a row reads its live selection from `RowSelectionFlags` and
    /// applies it with `selected(_:)`, so a cursor move changes no row input.
    var isSelected: Bool
    /// Pinned (member of any category).
    let isPinned: Bool
    /// Sensitive clips render masked.
    let isSensitive: Bool
    /// Image-like clips (real images and image files).
    let isImageLike: Bool
    /// True while OCR runs for this clip.
    let isOCRRunning: Bool
    /// Image has recognised text stored.
    let hasOCRText: Bool
    /// The search matched recognised text rather than the visible title.
    let matchedInOCR: Bool
    /// Quick-paste digit (1...9) shown as a keycap, nil when none.
    let quickPasteDigit: Int?
    /// A sensitive clip the keyboard revealed (Cmd+Shift+R).
    var isKeyRevealed = false

    /// Builds the model for `clip`. `parsedQuery` is `query` already parsed (rows share one parse).
    static func make(
        clip: Clip, isSelected: Bool, isPinned: Bool, isSensitive: Bool,
        isOCRRunning: Bool, query: String, parsedQuery: ParsedQuery? = nil,
        quickPasteDigit: Int? = nil, isKeyRevealed: Bool = false
    ) -> ClipCardModel {
        ClipCardModel(
            clipID: clip.id,
            title: clip.displayTitle,
            sourceApp: clip.sourceAppName,
            kindLabel: clip.kind.label,
            isSelected: isSelected,
            isPinned: isPinned,
            isSensitive: isSensitive,
            isImageLike: clip.isImageLike,
            isOCRRunning: isOCRRunning,
            hasOCRText: !(clip.ocrText ?? "").isEmpty,
            matchedInOCR: ocrMatched(clip: clip, query: query, parsed: parsedQuery),
            quickPasteDigit: quickPasteDigit.flatMap { (1...9).contains($0) ? $0 : nil },
            isKeyRevealed: isKeyRevealed && isSensitive
        )
    }

    /// A copy with `isSelected` set (for the accessibility contract and the colors of a row that reads its own flag).
    func selected(_ flag: Bool) -> ClipCardModel {
        var copy = self
        copy.isSelected = flag
        return copy
    }

    /// True when `query` hits the clip's OCR text but not its visible title.
    static func ocrMatched(clip: Clip, query: String, parsed: ParsedQuery? = nil) -> Bool {
        guard clip.isImageLike, !query.isEmpty, let text = clip.ocrText, !text.isEmpty else { return false }
        let terms = parsed ?? SearchHighlight.parsed(query)
        guard !SearchHighlight.ranges(in: text, for: terms, limit: 1).isEmpty else { return false }
        return SearchHighlight.ranges(in: clip.displayTitle, for: terms, limit: 1).isEmpty
    }

    /// VoiceOver label. Sensitive clips expose only kind and source app: never
    /// the content and never the user title (which may echo the content).
    var accessibilityLabel: String {
        if isSensitive {
            return "Sensitive \(kindLabel.lowercased()) clip" + (sourceApp.map { " from \($0)" } ?? "")
        }
        return "\(title), \(kindLabel)"
    }

    /// VoiceOver value: state flags only, joined.
    var accessibilityValue: String {
        var parts: [String] = [isSelected ? "selected" : "not selected"]
        if isPinned { parts.append("pinned") }
        if isSensitive { parts.append("masked, hold to reveal") }
        if isOCRRunning { parts.append("extracting text") } else if hasOCRText { parts.append("text extracted") }
        if matchedInOCR { parts.append("matched in image text") }
        return parts.joined(separator: ", ")
    }
}

/// Cached sensitivity decision so scanning runs once per clip, not per redraw.
enum CardSensitivity {
    private nonisolated(unsafe) static let scanCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 2000
        return cache
    }()

    /// Cache key from the clip id and a `ClipTextSignature` of the text (the whole text for short
    /// clips), so an in-place edit that keeps the length ("xxxx xxxx xxxx xxxx" -> "4111 1111 1111 1111")
    /// cannot reuse a stale verdict, without hashing a long clip in full on every redraw.
    static func cacheKey(id: Int64?, text: String) -> String {
        cacheKey(id: id, signature: ClipTextSignature(text))
    }

    private static func cacheKey(id: Int64?, signature: ClipTextSignature) -> String {
        "\(id ?? -1)-\(signature.cacheKey)"
    }

    private nonisolated(unsafe) static let contentKeyCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2000
        return cache
    }()

    /// `clip.contentKey` with the SHA-256 of a text clip memoized (PERF: it hashed the full text per
    /// row per body pass). Image and file keys are already cheap and are not cached.
    static func cachedContentKey(_ clip: Clip, signature: ClipTextSignature?) -> String {
        guard clip.contentKind == .text, let signature else { return clip.contentKey }
        let key = cacheKey(id: clip.id, signature: signature) as NSString
        if let hit = contentKeyCache.object(forKey: key) { return hit as String }
        let digest = clip.contentKey
        contentKeyCache.setObject(digest as NSString, forKey: key)
        return digest
    }

    /// Same rules as `SensitiveContent.isSensitive(clip:)` with the text scan cached.
    static func isSensitive(_ clip: Clip) -> Bool {
        // One signature serves both caches below.
        let signature: ClipTextSignature? = clip.contentKind == .text ? ClipTextSignature(clip.contentText) : nil
        if let entry = SensitiveFlagStore.current?.entry(for: cachedContentKey(clip, signature: signature)) {
            if let override = entry.userOverride { return override }
            if entry.confidence >= SensitiveContent.sensitiveThreshold { return true }
        }
        guard clip.contentKind == .text, let signature else { return false }
        let key = cacheKey(id: clip.id, signature: signature) as NSString
        if let hit = scanCache.object(forKey: key) { return hit.boolValue }
        let result = SensitiveContent.isSensitive(text: clip.contentText)
        scanCache.setObject(NSNumber(value: result), forKey: key)
        return result
    }
}

extension CardSensitivity {
    private nonisolated(unsafe) static let maskCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 1000
        return cache
    }()

    /// Single-line preview with recognised secrets bulleted, cached per clip.
    static func maskedLine(_ clip: Clip) -> String {
        let key = (cacheKey(id: clip.id, text: clip.contentText) + "\u{0}" + clip.previewText) as NSString
        if let hit = maskCache.object(forKey: key) { return hit as String }
        let line = SensitiveContent.maskedPreview(clip.previewText)
            .replacingOccurrences(of: "\n", with: " ")
        maskCache.setObject(line as NSString, forKey: key)
        return line
    }
}

/// `SearchHighlight.snippet` per clip and query, so a redraw never rescans a long clip.
enum MatchSnippetCache {
    private nonisolated(unsafe) static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 1000
        return cache
    }()

    /// Text around the match when the clip's preview does not show it, from the content, else the recognised text.
    static func snippet(for clip: Clip, query: String) -> String? {
        guard !query.isEmpty else { return nil }
        let key = "\(clip.id ?? -1)|\(clip.contentText.utf8.count)|\(clip.ocrText?.utf8.count ?? 0)|\(query)" as NSString
        if let hit = cache.object(forKey: key) { return hit.length == 0 ? nil : hit as String }
        let parsed = SearchHighlight.parsed(query)
        // Images have no text line of their own, so any recognised match is worth showing.
        let found = clip.isImageLike
            ? clip.ocrText.flatMap { SearchHighlight.snippet(of: $0, for: parsed, visible: 0) }
            : SearchHighlight.snippet(of: clip.contentText, for: parsed)
        cache.setObject((found ?? "") as NSString, forKey: key)
        return found
    }
}

/// Search-match highlighting for previews.
enum HighlightedPreview {
    /// `text` with every match of `query` marked; returns plain text when none. `parsed` is `query`
    /// already parsed (rows share one parse); nil parses it (memoized by query string).
    static func attributed(_ text: String, query: String, parsed: ParsedQuery? = nil, color: Color) -> AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty else { return result }
        for range in SearchHighlight.ranges(in: text, for: parsed ?? SearchHighlight.parsed(query)) {
            guard let target = Range(range, in: result) else { continue }
            result[target].backgroundColor = color.opacity(0.35)
            result[target].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }

    /// Number of marked runs, for tests.
    static func matchCount(_ text: String, query: String) -> Int {
        query.isEmpty ? 0 : SearchHighlight.ranges(in: text, for: query).count
    }
}
