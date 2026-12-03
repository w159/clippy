import Foundation

extension Notification.Name {
    /// Posted (main thread) with a `PasteResult` or a `PanelStatusNote` as `object`
    /// when a paste, merge, append or keystroke send needs the user's attention.
    /// `PanelStatusMessages.connect(_:panelVisible:)` forwards `PasteService.onResult`.
    static let clippyPasteResult = Notification.Name("ClippyPasteResult")
}

/// One user-facing status line for the panel banner (or the toast while the panel
/// is hidden). Carries metadata only, never clip content.
struct PanelStatusNote: Equatable {
    var message: String
    var severity: BannerSeverity
    /// The fix is the Accessibility privacy pane: the banner offers a button there.
    var needsAccessibility = false
}

/// Pure mapping from operation outcomes to banner text; messages carry
/// metadata only, never clip content.
enum PanelStatusMessages {
    /// Text and severity for a paste outcome, nil for a clean paste.
    static func status(for result: PasteResult) -> (message: String, severity: BannerSeverity)? {
        switch result {
        case .pasted:
            return nil
        case .copiedOnly(.accessibilityNotGranted):
            return ("Copied, but not pasted: Accessibility access is off. Turn Clippy on in System Settings \u{203A} Privacy & Security \u{203A} Accessibility, then press \u{2318}V.", .warning)
        case .copiedOnly(.targetNotActivated):
            return ("Copied, but the target app did not come forward. Press \u{2318}V to paste.", .warning)
        case .failed(let error):
            return (failureMessage(for: error), .danger)
        }
    }

    /// Says what failed, in the words of the failing step.
    private static func failureMessage(for error: PasteError) -> String {
        switch error {
        case .mediaMissing: return "Paste failed: the image data for this clip is missing."
        case .fileUnavailable: return "Paste failed: the file for this clip is no longer available."
        case .pasteboardWriteFailed: return "Paste failed: Clippy could not write to the clipboard."
        case .nothingToPaste: return "Nothing was pasted: only text clips can be pasted as one."
        case .targetChanged: return "Paste stopped because the active app changed. The remaining clips were not pasted."
        }
    }

    /// The banner note for a paste outcome, nil for a clean paste.
    static func note(for result: PasteResult) -> PanelStatusNote? {
        guard let status = status(for: result) else { return nil }
        var needsAccessibility = false
        if case .copiedOnly(.accessibilityNotGranted) = result { needsAccessibility = true }
        return PanelStatusNote(message: status.message, severity: status.severity, needsAccessibility: needsAccessibility)
    }

    /// Text for the storage-ceiling warning.
    static func storageMessage(_ usage: StorageUsage) -> String {
        let percent = usage.ceiling > 0 ? min(100, usage.count * 100 / usage.ceiling) : 100
        return "History is \(percent)% full (\(usage.count) of \(usage.ceiling) clips). Oldest clips will be removed at the limit."
    }

    /// Forwards a paste result to any open panel.
    static func post(_ result: PasteResult, center: NotificationCenter = .default) {
        center.post(name: .clippyPasteResult, object: result)
    }

    /// Forwards a status note to any open panel.
    static func post(_ note: PanelStatusNote, center: NotificationCenter = .default) {
        center.post(name: .clippyPasteResult, object: note)
    }

    /// Shows `note` where the user can see it: the panel banner while the panel
    /// is open, otherwise a toast (a hidden panel's banner would go unseen).
    @MainActor
    static func deliver(_ note: PanelStatusNote, panelVisible: Bool, center: NotificationCenter = .default,
                        toast: ((PanelStatusNote) -> Void)? = nil) {
        if panelVisible {
            post(note, center: center)
        } else if let toast {
            toast(note)
        } else {
            showToast(note)
        }
    }

    /// Routes every outcome of `service` (results and notices such as "pasted
    /// without formatting") through `deliver`. Without this nothing ever
    /// assigned `onResult`, so failures never reached the user.
    @MainActor
    static func connect(_ service: PasteService, panelVisible: @escaping () -> Bool,
                        center: NotificationCenter = .default, toast: ((PanelStatusNote) -> Void)? = nil) {
        service.onResult = { result in
            guard let note = PanelStatusMessages.note(for: result) else { return }
            deliver(note, panelVisible: panelVisible(), center: center, toast: toast)
        }
        service.onNotice = { note in
            deliver(note, panelVisible: panelVisible(), center: center, toast: toast)
        }
    }

    @MainActor private static let hud = PasteStackHUD()

    /// Toast for a note while the panel is hidden; failures stay a little longer.
    @MainActor
    static func showToast(_ note: PanelStatusNote) {
        hud.show(note.message, severity: note.severity, duration: note.severity == .danger ? 7 : 5)
    }
}
