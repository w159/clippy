import Foundation
import Vision

/// A selectable OCR recognition language.
struct OCRLanguage: Equatable, Identifiable {
    let code: String
    var id: String { code }
    /// Localized display name, falling back to the code.
    var name: String { Locale.current.localizedString(forIdentifier: code) ?? code }
}

/// Computes a value at most once and hands the same value to every later caller. Thread-safe.
final class OnceCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    private var computations = 0

    init() {}

    /// The cached value, or nil before the first `value(_:)` finished.
    var cached: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// How many times `compute` ran: 1 after any number of `value(_:)` calls.
    var computeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return computations
    }

    /// Returns the cached value, running `compute` first when there is none. Concurrent callers wait for one run.
    func value(_ compute: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let stored { return stored }
        let made = compute()
        stored = made
        computations += 1
        return made
    }
}

/// Supported-language list with a static fallback and selection helpers.
enum OCRLanguageList {
    /// Process-wide cache of Vision's language list; the answer cannot change while the app runs.
    private static let cache = OnceCache<[OCRLanguage]>()

    /// The list when it was already computed, without computing it.
    static var cachedSupported: [OCRLanguage]? { cache.cached }

    /// Languages for the picker, computed on a background task the first time and cached for the process.
    static func loadSupported() async -> [OCRLanguage] {
        if let hit = cache.cached { return hit }
        return await Task.detached(priority: .userInitiated) { cache.value { supported() } }.value
    }

    /// Used when Vision cannot report its languages.
    static let fallback = ["en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR", "zh-Hans", "zh-Hant", "yue-Hans", "yue-Hant", "ko-KR", "ja-JP", "ru-RU", "uk-UA", "th-TH", "vi-VT", "ar-SA"]

    /// Languages for the picker: Vision's own list when available, else the fallback. Sorted, deduplicated.
    static func supported(query: () -> [String]? = visionQuery) -> [OCRLanguage] {
        let reported = query() ?? []
        let codes = reported.isEmpty ? fallback : reported
        return Array(Set(codes)).sorted().map(OCRLanguage.init(code:))
    }

    /// Lightweight Vision call for accurate-level languages.
    static func visionQuery() -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return try? request.supportedRecognitionLanguages()
    }

    /// Returns `selected` with `code` toggled. Order follows first selection.
    static func toggled(_ code: String, in selected: [String]) -> [String] {
        selected.contains(code) ? selected.filter { $0 != code } : selected + [code]
    }

    /// Summary line for the pane: empty selection means automatic detection.
    static func summary(_ selected: [String]) -> String {
        selected.isEmpty ? "Automatic (Vision detects the language)" : selected.map { Locale.current.localizedString(forIdentifier: $0) ?? $0 }.joined(separator: ", ")
    }
}
