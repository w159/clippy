import AppKit

/// How far back "Forget Recent Clips" reaches.
enum ForgetWindow: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes, oneHour, oneDay

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .oneDay: return 24 * 60 * 60
        }
    }

    /// Menu title, e.g. "Last 15 Minutes\u{2026}".
    var menuTitle: String {
        switch self {
        case .fifteenMinutes: return "Last 15 Minutes\u{2026}"
        case .oneHour: return "Last Hour\u{2026}"
        case .oneDay: return "Last 24 Hours\u{2026}"
        }
    }

    /// The span in a sentence, e.g. "the last 15 minutes".
    var phrase: String {
        switch self {
        case .fifteenMinutes: return "the last 15 minutes"
        case .oneHour: return "the last hour"
        case .oneDay: return "the last 24 hours"
        }
    }

    func cutoff(now: Date = Date()) -> Date { now.addingTimeInterval(-seconds) }
}

/// Asks, then deletes the unfiled clips copied in a recent window. Shared by the menu bar menu and the palette.
@MainActor
enum ForgetRecentClips {
    /// The confirmation text for `count` clips.
    static func message(count: Int, window: ForgetWindow) -> (title: String, detail: String) {
        if count == 0 {
            return ("Nothing to forget", "No unpinned clips were copied in \(window.phrase).")
        }
        let noun = count == 1 ? "1 clip" : "\(count) clips"
        return ("Forget \(noun) from \(window.phrase)?",
                "They are deleted from Clippy's history. Pinned and filed clips are kept. This can't be undone.")
    }

    /// Shows the confirmation and deletes on Forget. Returns the number deleted, 0 when there was nothing
    /// or the user cancelled, nil on a storage error.
    @discardableResult
    static func confirmAndForget(_ window: ForgetWindow, database: ClipDatabase, now: Date = Date()) -> Int? {
        let cutoff = window.cutoff(now: now)
        let count: Int
        do { count = try database.countUnfiledClips(since: cutoff) } catch {
            ClippyLog.error("Forget recent: count failed: \(error)", category: ClippyLog.storage)
            return nil
        }
        let text = message(count: count, window: window)
        let alert = NSAlert()
        alert.messageText = text.title
        alert.informativeText = text.detail
        if count == 0 {
            alert.addButton(withTitle: "OK")
            NSApp.activate()
            alert.runModal()
            return 0
        }
        alert.alertStyle = .warning
        let forget = alert.addButton(withTitle: "Forget")
        forget.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return 0 }
        do {
            let ids = try database.deleteUnfiledClips(since: cutoff)
            ids.forEach { ClipSpotlightIndexer.remove(clipID: $0) }
            ClippyLog.info("Forget recent: deleted \(ids.count) clips from \(window.phrase)", category: ClippyLog.storage)
            return ids.count
        } catch {
            ClippyLog.error("Forget recent failed: \(error)", category: ClippyLog.storage)
            return nil
        }
    }
}
