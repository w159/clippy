import AppKit
import SwiftUI

/// Encryption of the saved history: on/off, the recovery code, and access for Clippy's own helpers.
struct SecurityEncryptionSection: View {
    @Binding var notice: PaneNotice?
    @State private var isOn = HistoryEncryption.isActive
    @State private var problem: String?
    @State private var helpersAllowed = HistoryBridgePreference.isEnabled()
    @State private var sheet: HistoryEncryptionSheet.Purpose?
    @State private var confirmingOff = false

    /// Creates the section.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    private static let footer = "Encrypts clips, images, drafts and backups on this Mac, so copied files are unreadable and "
        + "other programs cannot open them. It does not protect an unlocked Mac, exported archives, iCloud sync, "
        + "snippets, scripts, or copies made before you turned it on. Spotlight does not show clips while this is on."

    var body: some View {
        PaneSection("Encryption", footer: Self.footer) {
            SettingsRow(title: "Encrypt saved history",
                        detail: Text(isOn ? "On. The key is in your Keychain." : "Clippy restarts to convert your history.")) {
                // The switch asks first; it only moves once the history really changed form.
                Toggle("Encrypt saved history", isOn: Binding(get: { isOn }, set: { wanted in
                    if wanted { sheet = .turnOn } else { confirmingOff = true }
                })).labelsHidden()
            }
            .settingsRow("security.encryption")
            if let problem { SettingsStatusLine(kind: .warning, text: problem) }
            if isOn {
                SettingsRow(title: "Recovery code", detail: Text("Unlocks your history if the Keychain key is ever lost.")) {
                    Button("New Code\u{2026}") { sheet = .replaceCode }
                }
                SettingsRow(title: "Command line tool and MCP server",
                            detail: Text("Lets them use your clips through Clippy while it runs. Any program you run can then ask too.")) {
                    Toggle("Command line tool and MCP server", isOn: $helpersAllowed).labelsHidden()
                        .onChange(of: helpersAllowed) { _, value in setHelpersAllowed(value) }
                }
            }
        }
        .settingsPaneTask { problem = (try? HistoryEncryption.loadState(in: HistoryEncryption.defaultSupportDirectory))?.lastProblem }
        .onChange(of: AppSettings.shared.storageRevision) { _, _ in
            helpersAllowed = HistoryBridgePreference.isEnabled()
            Self.applyBridgeSetting()
        }
        .sheet(item: $sheet) { purpose in
            HistoryEncryptionSheet(purpose: purpose) { result in
                sheet = nil
                if let result { notice = result }
            }
        }
        .confirmationDialog("Turn off encryption?", isPresented: $confirmingOff) {
            Button("Turn Off and Restart", role: .destructive) { turnOff() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clippy restarts and writes your clips, images and backups back as readable files.")
        }
    }

    private func setHelpersAllowed(_ value: Bool) {
        // A pane reset re-reads the stored value; writing it back would recreate the key.
        guard value != HistoryBridgePreference.isEnabled() else { return }
        UserDefaults.standard.set(value, forKey: HistoryBridgePreference.key)
        Self.applyBridgeSetting()
    }

    private static func applyBridgeSetting() { (NSApp.delegate as? AppDelegate)?.syncHistoryBridge() }

    private func turnOff() {
        do {
            try HistoryEncryption.requestTurnOff()
            AppRelauncher.relaunch { HistoryEncryption.cancelRequest() }
        } catch {
            notice = .failure(error.localizedDescription)
        }
    }
}

/// Shows a new recovery code and has the user confirm it is saved. Turning encryption on then
/// restarts Clippy; replacing the code takes effect at once.
struct HistoryEncryptionSheet: View {
    enum Purpose: String, Identifiable {
        case turnOn, replaceCode
        var id: String { rawValue }
    }

    @Environment(\.clippyTokens) private var tokens
    let purpose: Purpose
    let onClose: (PaneNotice?) -> Void
    @State private var code: RecoveryCode
    @State private var saved = false
    @State private var failure: String?

    init(purpose: Purpose, code: RecoveryCode = .random(), onClose: @escaping (PaneNotice?) -> Void) {
        self.purpose = purpose
        self.onClose = onClose
        _code = State(initialValue: code)
    }

    private var isTurningOn: Bool { purpose == .turnOn }

    var body: some View {
        VStack(alignment: .leading, spacing: tokens.metrics.space.three) {
            Text(isTurningOn ? "Encrypt saved history" : "New recovery code").font(.headline)
            Text(isTurningOn
                ? "Save this recovery code somewhere other than this Mac. If the key in your Keychain is ever lost, only this code can open your history."
                : "Save this code somewhere other than this Mac. Your old code stops working.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(code.formatted)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityLabel("Recovery code")
                    .accessibilityValue(code.formatted)
                Spacer(minLength: tokens.metrics.space.three)
                Button("Copy") { copyCode() }
                Button("Save\u{2026}") { saveCode() }
            }
            .controlSize(.small)
            .padding(tokens.metrics.space.two)
            .background(tokens.surfaceInset, in: RoundedRectangle(cornerRadius: ClippyRadius.inset, style: .continuous))
            Toggle("I saved the recovery code", isOn: $saved).toggleStyle(.checkbox)
            if let failure { SettingsStatusLine(kind: .failure, text: failure) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onClose(nil) }.keyboardShortcut(.cancelAction)
                Button(isTurningOn ? "Encrypt and Restart" : "Use New Code") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!saved)
            }
        }
        .padding(tokens.metrics.space.four)
        .frame(width: 440)
    }

    private func copyCode() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(code.formatted, forType: .string)
        // Clipboard managers, Clippy included, leave items with this marker out of their history.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.writeObjects([item])
    }

    private func saveCode() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Clippy recovery code.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data("Clippy recovery code: \(code.formatted)\n".utf8).write(to: url, options: .atomic)
            failure = nil
        } catch {
            failure = "The code was not saved: \(error.localizedDescription)"
        }
    }

    private func confirm() {
        do {
            if isTurningOn {
                try HistoryEncryption.requestTurnOn(recoveryCode: code)
                onClose(nil)
                // After the sheet is gone, so quitting is not held up by it.
                DispatchQueue.main.async { AppRelauncher.relaunch { HistoryEncryption.cancelRequest() } }
            } else {
                try HistoryEncryption.replaceRecoveryCode(with: code)
                onClose(.success("The new recovery code is in use."))
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}

#Preview("Encryption sheet") {
    HistoryEncryptionSheet(purpose: .turnOn) { _ in }
}
