import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Writes a clip to the pasteboard and simulates Cmd-V into the frontmost
/// app. The keystroke needs Accessibility permission; without it the clip
/// still lands on the clipboard for a manual paste.
///
/// Pasteboard writes are checked (CAP-01): a failed write returns
/// `.failed(...)` and no keystroke is sent. The delivery step waits for the
/// paste target to be key again via an activation notification rather than a
/// fixed sleep (CAP-06). Every final outcome is also sent to `onResult` so the
/// app can show a banner.
@MainActor
final class PasteService {
    private let monitor: ClipboardMonitor
    /// Always the monitor's pasteboard, so own-write accounting measures the
    /// pasteboard that is actually written.
    private var pasteboard: NSPasteboard { monitor.pasteboard }
    private let settings = AppSettings.shared
    private let flavorStore: FlavorStore
    private let media: MediaStore

    /// Sends Cmd+V (`move == false`) or Cmd+Option+V; returns false when the
    /// keystroke could not be posted (no Accessibility permission).
    private let sendKeystroke: (_ move: Bool) -> Bool
    /// Bundle id of the frontmost app.
    private let frontmostBundleID: () -> String?
    private let activationCenter: NotificationCenter
    private let activationTimeout: TimeInterval
    /// Clippy's own bundle id: never a paste target.
    private let ownBundleID: String?
    /// Writes an image clip's items in one call; injectable so a failed write is testable.
    private let imageWriter: (NSPasteboard, [NSPasteboardItem]) -> Bool

    /// Called on the main thread with the final outcome of every paste.
    /// `PanelStatusMessages.connect` assigns it at launch so the user sees failures.
    var onResult: ((PasteResult) -> Void)?
    /// Called with a note about a paste that still happened but degraded
    /// (for example "pasted without formatting") or a keystroke send that was refused.
    var onNotice: ((PanelStatusNote) -> Void)?

    /// Loads the RTF/HTML a list clip omits; injectable so a read failure is testable.
    private let richContentLoader: (Clip) throws -> Clip
    /// Set while a write falls back to plain text; reported once the write succeeded.
    private var pendingNotice: PanelStatusNote?

    /// Minimum gap between the discrete Cmd+V events of a sequence: the time the
    /// target needs to read the pasteboard before it is overwritten. It is a
    /// pacing floor, not a focus wait; focus is verified per step.
    static let interPasteInterval: TimeInterval = 0.15

    static let finderBundleID = "com.apple.finder"

    init(
        monitor: ClipboardMonitor,
        sendKeystroke: @escaping (_ move: Bool) -> Bool = PasteService.postKeystroke,
        frontmostBundleID: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        activationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        activationTimeout: TimeInterval = 0.6,
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        richContentLoader: ((Clip) throws -> Clip)? = nil,
        imageWriter: @escaping (NSPasteboard, [NSPasteboardItem]) -> Bool = { $0.writeObjects($1) }
    ) {
        self.imageWriter = imageWriter
        self.monitor = monitor
        self.media = monitor.database.media
        self.flavorStore = FlavorStore(directory: monitor.database.media.sidecarDirectory)
        self.sendKeystroke = sendKeystroke
        self.frontmostBundleID = frontmostBundleID
        self.activationCenter = activationCenter
        self.activationTimeout = activationTimeout
        self.ownBundleID = ownBundleID
        let database = monitor.database
        self.richContentLoader = richContentLoader ?? { try database.withRichContent($0) }
    }

    // MARK: - Public API

    /// Writes `clip` to the pasteboard and sends Cmd+V into the target app.
    /// Returns `.failed` immediately when the write fails; otherwise `.pasted`
    /// means the keystroke is scheduled, and the final outcome (which may be
    /// `.copiedOnly`) arrives through `completion` and `onResult`.
    /// Terminals and IDEs get plain text regardless of `asPlainText` (see
    /// `PasteProfiles`); `route` selects the FEAT-19 rule (`PasteProfileDecision`).
    @discardableResult
    func paste(_ clip: Clip, asPlainText: Bool, route: PasteRoute = .paste,
               completion: ((PasteResult) -> Void)? = nil) -> PasteResult {
        let target = pasteTarget()
        let plain = PasteProfileDecision.shouldPastePlain(route: route, bundleID: target, callerAsksPlain: asPlainText)
        if case .failure(let error) = write(clip, asPlainText: plain) {
            return finish(.failed(error), completion)
        }
        deliver(move: false, target: target, completion: completion)
        return .pasted
    }

    /// Pastes several clips one after another as discrete Cmd-V events, in order.
    /// Each lands at the current cursor; Clippy cannot move the target's cursor
    /// between events, so consecutive pastes concatenate where the caret is.
    /// Stops with `.failed(.targetChanged)` if the active app changes mid-way.
    func pasteSequence(_ clips: [Clip], asPlainText: Bool, completion: ((PasteResult) -> Void)? = nil) {
        guard !clips.isEmpty else { _ = finish(.failed(.nothingToPaste), completion); return }
        let target = pasteTarget()
        let plain = PasteProfileDecision.shouldPastePlain(
            route: .multiPasteSequence, bundleID: target, callerAsksPlain: asPlainText)
        func step(_ index: Int) {
            guard index < clips.count else { _ = finish(.pasted, completion); return }
            ActivationWaiter.wait(
                until: { [self] in isTargetActive(target) }, timeout: activationTimeout, center: activationCenter
            ) { [self] ready in
                guard ready else {
                    if index == 0 {
                        // `.copiedOnly` means "on the clipboard": nothing was written yet, so write the first clip.
                        if case .failure(let error) = write(clips[0], asPlainText: plain) {
                            _ = finish(.failed(error), completion)
                        } else {
                            _ = finish(.copiedOnly(.targetNotActivated), completion)
                        }
                    } else {
                        _ = finish(.failed(.targetChanged), completion)
                    }
                    return
                }
                if case .failure(let error) = write(clips[index], asPlainText: plain) {
                    _ = finish(.failed(error), completion)
                    return
                }
                guard sendKeystroke(false) else { _ = finish(.copiedOnly(.accessibilityNotGranted), completion); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.interPasteInterval) { step(index + 1) }
            }
        }
        step(0)
    }

    /// Joins the text of several clips with `separator` and pastes once.
    /// Image clips are skipped (text-only join).
    @discardableResult
    func pasteCombined(_ clips: [Clip], separator: String = "\n", asPlainText: Bool,
                       completion: ((PasteResult) -> Void)? = nil) -> PasteResult {
        guard let text = ClipMerge.mergedText(clips, separator: separator) else {
            return finish(.failed(.nothingToPaste), completion)
        }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              performWrite({ pasteboard.clearContents(); return pasteboard.writeObjects([item]) })
        else { return finish(.failed(.pasteboardWriteFailed), completion) }
        // Images in a mixed selection were dropped from the join: say so rather than paste silently.
        if let note = ClipMerge.skippedNote(ClipMerge.skippedCount(clips)) { onNotice?(note) }
        deliver(move: false, target: pasteTarget(), completion: completion)
        return .pasted
    }

    /// Pastes a file clip, optionally using Cmd+Option+V (Finder "Move Item Here")
    /// instead of Cmd+V. The move keystroke is only sent while Finder is the
    /// active app; anywhere else a plain Cmd+V is sent, since Cmd+Option+V means
    /// something else in other apps. No effect when the clip is not a file kind.
    @discardableResult
    func pasteFile(_ clip: Clip, move: Bool, completion: ((PasteResult) -> Void)? = nil) -> PasteResult {
        guard clip.contentKind == .file else { return finish(.failed(.nothingToPaste), completion) }
        if case .failure(let error) = write(clip, asPlainText: false) {
            return finish(.failed(error), completion)
        }
        deliver(move: move, target: pasteTarget(), completion: completion)
        return .pasted
    }

    /// Writes `clip` to the pasteboard without sending Cmd+V. Used by the
    /// copy-only click mode and the keystroke engine (which types the text
    /// directly instead of pasting).
    @discardableResult
    func copy(_ clip: Clip, asPlainText: Bool) -> Result<Void, PasteError> {
        let result = write(clip, asPlainText: asPlainText)
        if case .failure(let error) = result { onResult?(.failed(error)) }
        return result
    }

    /// Types `clip` into the target app as keystrokes. Accessibility is checked
    /// first: without it nothing would be typed, so the clipboard is left alone,
    /// the user is told, and `prepare` (hiding the panel) is not run. Otherwise
    /// `prepare` runs, the clip is copied (as before) and typing starts after `delay`.
    @discardableResult
    func sendAsKeystrokes(_ clip: Clip, using keystrokes: KeystrokeService, delay: TimeInterval = 0.15,
                          prepare: () -> Void = {}) -> KeystrokePreflight {
        let text = clip.contentText
        let check = keystrokes.preflight(text)
        guard check == .ready else {
            if let note = check.note { onNotice?(note) }
            return check
        }
        prepare()
        copy(clip, asPlainText: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { keystrokes.type(text) }
        return check
    }

    // MARK: - Delivery

    /// The app a paste should land in: the frontmost app, or the last external
    /// app while Clippy itself is frontmost.
    private func pasteTarget() -> String? {
        let front = frontmostBundleID()
        if front != nil, front != ownBundleID { return front }
        return monitor.sourceTracker.lastExternalApp?.bundleID ?? front
    }

    private func isTargetActive(_ target: String?) -> Bool {
        guard let front = frontmostBundleID() else { return false }
        if let target { return front == target }
        return front != ownBundleID
    }

    private func deliver(move: Bool, target: String?, completion: ((PasteResult) -> Void)?) {
        ActivationWaiter.wait(
            until: { [self] in isTargetActive(target) }, timeout: activationTimeout, center: activationCenter
        ) { [self] ready in
            guard ready else { _ = finish(.copiedOnly(.targetNotActivated), completion); return }
            let useMove = move && frontmostBundleID() == Self.finderBundleID
            // The move label promises more than a plain paste delivers outside Finder: say so.
            if move, !useMove {
                onNotice?(PanelStatusNote(message: "Pasted as a copy: moving a file only works in Finder.", severity: .warning))
            }
            let sent = sendKeystroke(useMove)
            _ = finish(sent ? .pasted : .copiedOnly(.accessibilityNotGranted), completion)
        }
    }

    private func finish(_ result: PasteResult, _ completion: ((PasteResult) -> Void)?) -> PasteResult {
        onResult?(result)
        completion?(result)
        return result
    }

    // MARK: - Pasteboard writing

    /// With move-to-top off (the default), our own pasteboard write is
    /// invisible to the monitor so history order stays stable; exactly the
    /// change counts this write produced are skipped (CAP-02).
    private func performWrite(_ body: () -> Bool) -> Bool {
        settings.movePastedItemToTop ? body() : monitor.performOwnWrite(body)
    }

    private func write(_ clip: Clip, asPlainText: Bool) -> Result<Void, PasteError> {
        pendingNotice = nil
        var failure: PasteError?
        let wrote = performWrite {
            switch writeContents(of: clip, asPlainText: asPlainText) {
            case .success: return true
            case .failure(let error): failure = error; return false
            }
        }
        if wrote {
            if let note = pendingNotice { onNotice?(note) }
            pendingNotice = nil
            return .success(())
        }
        pendingNotice = nil
        return .failure(failure ?? .pasteboardWriteFailed)
    }

    /// Everything is loaded and validated before the pasteboard is cleared, so a
    /// clip whose bytes are gone fails without wiping what the user had copied.
    private func writeContents(of clip: Clip, asPlainText: Bool) -> Result<Void, PasteError> {
        switch clip.contentKind {
        case .image:
            guard let filename = clip.mediaFilename,
                  let data = try? media.data(for: filename), !data.isEmpty
            else { return .failure(.mediaMissing) }
            let flavors = flavorStore.restore(key: clip.contentKey)?.items.first?.flavors ?? []
            // Every representation goes into one item before the pasteboard is touched, and the
            // item is written in one call, so a clip that cannot be written never wipes what the
            // user had copied.
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .png) else { return .failure(.pasteboardWriteFailed) }
            // Original flavors (JPEG, TIFF, PDF...) captured with the image go
            // back exactly as they were; a derived TIFF is only added when none
            // was preserved, because some AppKit apps only read TIFF.
            var hasTIFF = false
            for flavor in flavors where item.setData(flavor.data, forType: NSPasteboard.PasteboardType(flavor.type)) {
                hasTIFF = hasTIFF || flavor.type == NSPasteboard.PasteboardType.tiff.rawValue
            }
            if !hasTIFF, let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
            let previous = copiesOfCurrentItems()
            pasteboard.clearContents()
            guard imageWriter(pasteboard, [item]) else {
                // Put back what the user had copied; the failed write may already have cleared it.
                pasteboard.clearContents()
                if !previous.isEmpty { _ = pasteboard.writeObjects(previous) }
                return .failure(.pasteboardWriteFailed)
            }
            return .success(())
        case .file:
            guard let fileURL = resolvedFileURL(for: clip) else { return .failure(.fileUnavailable) }
            pasteboard.clearContents()
            return pasteboard.writeObjects([fileURL as NSURL]) ? .success(()) : .failure(.pasteboardWriteFailed)
        case .text:
            // List clips are light (no RTF/HTML); the formatting is read here, once, at paste time.
            var source = clip
            if !asPlainText {
                do {
                    source = try richContentLoader(clip)
                } catch {
                    // Falls back to the plain clip, so formatting is lost; tell the user, not only the log.
                    ClippyLog.error("Rich content read failed, pasting without formatting: \(error)",
                                    category: ClippyLog.storage)
                    pendingNotice = PanelStatusNote(
                        message: "Pasted without formatting: Clippy could not read this clip\u{2019}s stored formatting.",
                        severity: .warning)
                }
            }
            let items = textItems(for: source, asPlainText: asPlainText)
            guard !items.isEmpty else { return .failure(.pasteboardWriteFailed) }
            pasteboard.clearContents()
            return pasteboard.writeObjects(items) ? .success(()) : .failure(.pasteboardWriteFailed)
        }
    }

    /// Independent copies of what is on the pasteboard now (every type of every item), kept so a
    /// failed write can put it back.
    private func copiesOfCurrentItems() -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { original in
            let copy = NSPasteboardItem()
            for type in original.types {
                if let data = original.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    /// Pasteboard items for a text clip: the plain string, plus (unless plain
    /// text was asked for) RTF, HTML and every preserved flavor, and one item per
    /// original item for a multi-item copy.
    private func textItems(for clip: Clip, asPlainText: Bool) -> [NSPasteboardItem] {
        let snapshot = asPlainText ? nil : flavorStore.restore(key: clip.contentKey)
        let sources = snapshot?.items ?? [PasteboardSnapshot.Item(string: nil, flavors: [])]
        var items: [NSPasteboardItem] = []
        for (index, source) in sources.enumerated() {
            let item = NSPasteboardItem()
            // Plain text comes from the stored raw String, never round-tripped
            // through attributed strings, so it comes back byte for byte. The
            // clip's text is the whole (joined) copy, so it is used for a single
            // item; a multi-item copy restores each item's own string.
            let string = sources.count > 1 ? (source.string ?? (index == 0 ? clip.contentText : nil)) : clip.contentText
            if let string { item.setString(string, forType: .string) }
            if index == 0, !asPlainText {
                if let rtf = clip.contentRTF { item.setData(rtf, forType: .rtf) }
                if let html = clip.contentHTML { item.setData(html, forType: .html) }
            }
            for flavor in source.flavors {
                item.setData(flavor.data, forType: NSPasteboard.PasteboardType(flavor.type))
            }
            items.append(item)
        }
        return items
    }

    /// Where files are written for a paste while the history is not encrypted.
    nonisolated static var plainPasteDirectory: URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Clippy", isDirectory: true)
    }

    /// Resolves the best available URL for a file clip.
    /// Prefers the original path when the file still exists; falls back to writing
    /// the stored bytes to a temp file named after the original display name.
    private func resolvedFileURL(for clip: Clip) -> URL? {
        // Prefer the live original.
        if let path = clip.filePath {
            let original = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: original.path) {
                return original
            }
        }

        // Fall back to the stored copy: write bytes to a per-session temp file.
        guard let mediaFilename = clip.mediaFilename else { return nil }
        // The injected store, not the global database's: a service built on another database reads its own media.
        guard let data = try? media.data(for: mediaFilename) else { return nil }

        // Use the clip's display name (original filename) as the temp filename
        // so the receiving app sees a meaningful name rather than the hash.
        let displayName = clip.filePath.map { URL(fileURLWithPath: $0).lastPathComponent }
                       ?? clip.contentText
        let safeName = displayName.isEmpty ? mediaFilename : displayName
        let tempDir = HistoryEncryption.isActive ? ProtectedFile.readableDirectory : Self.plainPasteDirectory
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempURL = tempDir.appendingPathComponent(safeName)
        do {
            try data.write(to: tempURL, options: .atomic)
            return tempURL
        } catch {
            return nil
        }
    }

    /// Posts Cmd+V, or Cmd+Option+V when `move` is set. False without
    /// Accessibility permission.
    nonisolated static func postKeystroke(move: Bool) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        let flags: CGEventFlags = move ? [.maskCommand, .maskAlternate] : .maskCommand
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}

/// Finds the clip a paste hotkey should paste, keeping a read failure
/// distinguishable from an empty history (a `try?` hid the difference).
enum RecentClipLookup {
    case clip(Clip)
    /// History has no clip at that position.
    case empty
    /// The database read failed.
    case failed

    /// `fetch(limit)` returns the newest `limit` clips, newest first.
    static func find(offset: Int, fetch: (Int) throws -> [Clip]) -> RecentClipLookup {
        do {
            let clips = try fetch(offset + 1)
            return clips.count > offset ? .clip(clips[offset]) : .empty
        } catch {
            ClippyLog.error("Paste hotkey could not read the history: \(error)", category: ClippyLog.storage)
            return .failed
        }
    }

    /// The banner message when there is nothing to paste, nil when a clip was found.
    var note: PanelStatusNote? {
        switch self {
        case .clip:
            return nil
        case .empty:
            return PanelStatusNote(message: "Nothing to paste: there is no clip at that position in your history.",
                                   severity: .warning)
        case .failed:
            return PanelStatusNote(message: "Nothing was pasted: Clippy could not read your clipboard history.",
                                   severity: .danger)
        }
    }
}
