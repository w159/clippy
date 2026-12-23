import AppKit

extension AppDelegate {
    /// Asks for the recovery code (or another try) when the encrypted history could not be
    /// opened for want of its key. Returns false for errors this alert cannot help with.
    func presentHistoryKeyAlert() -> Bool {
        guard let error = ClipDatabase.loadError as? HistoryEncryptionError else { return false }
        switch error {
        case .keyMissing, .wrongKey, .keychain: break
        default: return false
        }
        var message = error.localizedDescription
        while true {
            let alert = NSAlert()
            alert.messageText = "Clippy cannot open your encrypted history."
            alert.informativeText = "\(message)\n\nEnter your recovery code, or try the Keychain again. Nothing is deleted."
            alert.alertStyle = .critical
            let field = RecoveryCodeField.make()
            alert.accessoryView = field
            alert.addButton(withTitle: "Unlock")
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "Quit")
            alert.window.initialFirstResponder = field
            NSApp.activate()
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    guard let code = RecoveryCode(typed: field.stringValue) else { throw HistoryEncryptionError.wrongRecoveryCode }
                    try HistoryEncryption.recover(with: code)
                } catch {
                    message = error.localizedDescription
                    continue
                }
            case .alertSecondButtonReturn: break
            default:
                NSApp.terminate(nil)
                return true
            }
            if ClipDatabase.retryLoad() != nil {
                continueLaunch()
                return true
            }
            message = ClipDatabase.loadError?.localizedDescription ?? message
        }
    }
}

/// Asks for the recovery code of a backup that this Mac has no key for.
@MainActor
enum BackupRecoveryCodePrompt {
    /// Nil when the user cancelled. `problem` is what went wrong with the last try.
    static func ask(_ problem: String?) -> RecoveryCode? {
        var problem = problem
        while true {
            let alert = NSAlert()
            alert.messageText = "This backup was encrypted with another key."
            alert.informativeText = [problem, "Enter the recovery code that was in use when the backup was made."]
                .compactMap { $0 }.joined(separator: "\n\n")
            let field = RecoveryCodeField.make()
            alert.accessoryView = field
            alert.addButton(withTitle: "Restore")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            if let code = RecoveryCode(typed: field.stringValue) { return code }
            problem = HistoryEncryptionError.wrongRecoveryCode.localizedDescription
        }
    }
}

@MainActor
private enum RecoveryCodeField {
    static func make() -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX"
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.setAccessibilityLabel("Recovery code")
        return field
    }
}

/// The small window shown while a conversion runs at launch. A short one never shows it.
@MainActor
final class HistoryConversionWindow {
    private var panel: NSPanel?
    private var timer: Timer?
    private let bar = NSProgressIndicator()

    func start() {
        let started = Date()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let progress = HistoryEncryption.progress else { return }
                if self.panel == nil, Date().timeIntervalSince(started) > 0.6 { self.show(progress) }
                self.bar.doubleValue = progress.fraction
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func finish() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
    }

    private func show(_ progress: HistoryEncryption.Progress) {
        let label = NSTextField(labelWithString: progress.isEncrypting
            ? "Encrypting your clip history\u{2026}" : "Decrypting your clip history\u{2026}")
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.controlSize = .small
        let stack = NSStackView(views: [label, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 72),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Clippy"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = stack
        bar.widthAnchor.constraint(equalToConstant: 268).isActive = true
        panel.center()
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
