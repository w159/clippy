import SwiftUI

/// App lock (Touch ID / password) settings plus the managed-preferences status list.
struct SecurityAppLockSection: View {
    @Environment(\.clippyTokens) private var tokens
    @Binding var notice: PaneNotice?
    @State private var enabled = AppLockPreferences().isEnabled
    @State private var idleMinutes = AppLockPreferences().idleMinutes
    @State private var testing = false

    private let preferences = AppLockPreferences()

    /// Creates the section.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    private var lockForced: Bool { AppSettings.isForced(AppLockPreferences.enabledKey) }
    private var idleForced: Bool { AppSettings.isForced(AppLockPreferences.idleMinutesKey) }
    private var forcedKeys: [String] { ManagedSettingKeys.all.filter { AppSettings.isForced($0) } }

    var body: some View {
        Group {
            PaneSection("App lock", footer: "When on, the panel asks for Touch ID or your password every time it opens and after the idle time set above.") {
                SettingsRow(title: "Require authentication", detail: lockForced ? Text("Set by your organization.") : nil, enabled: !lockForced) {
                    Toggle("Require authentication", isOn: $enabled).labelsHidden()
                        .onChange(of: enabled) { _, value in setEnabled(value) }
                }
                SettingsRow(title: "Lock after idle", detail: Text("\(idleMinutes) minute\(idleMinutes == 1 ? "" : "s")"), enabled: enabled && !idleForced) {
                    Stepper("Lock after idle", value: $idleMinutes, in: AppLockPreferences.idleRange).labelsHidden()
                        .onChange(of: idleMinutes) { _, value in
                            // A pane reset re-reads the stored value; writing it back would recreate the key.
                            guard value != preferences.idleMinutes else { return }
                            preferences.idleMinutes = value
                            AppLock.shared.preferencesChanged()
                        }
                }
                SettingsRow(title: "Test authentication", detail: Text("Checks that Touch ID or your password works. Does not lock the app.")) {
                    Button(testing ? "Waiting\u{2026}" : "Test") { runTest() }.disabled(testing)
                }
            }
            managedSection
        }
        // "Reset this pane" and Import rewrite the keys behind the controls; re-read them and re-apply the lock state.
        .onChange(of: AppSettings.shared.storageRevision) { _, _ in
            enabled = preferences.isEnabled
            idleMinutes = preferences.idleMinutes
            AppLock.shared.preferencesChanged()
        }
    }

    private var managedSection: some View {
        PaneSection("Managed by your organization", footer: "Locked settings come from an MDM configuration profile and cannot be changed here.") {
            if forcedKeys.isEmpty {
                SettingsRow(title: "No settings are locked", detail: Text("Every setting can be changed on this Mac.")) { EmptyView() }
            } else {
                ForEach(forcedKeys, id: \.self) { key in
                    SettingsRow(title: LocalizedStringKey(key)) {
                        Image(systemName: "lock.fill").foregroundStyle(tokens.textSecondary).accessibilityLabel("Locked")
                    }
                }
            }
        }
    }

    private func setEnabled(_ value: Bool) {
        guard value != preferences.isEnabled else { return }
        if value, let reason = LocalAuthenticator.unavailableReason() {
            // Enabling locks right away; with no password set nothing could ever unlock it, so refuse and say why.
            enabled = false
            notice = .failure(reason)
            return
        }
        preferences.isEnabled = value
        AppLock.shared.preferencesChanged()
        if value { notice = .info("App lock is on. Clippy is locked now.") }
    }

    private func runTest() {
        testing = true
        LocalAuthenticator().authenticateWithResult(reason: "Test Clippy authentication") { result in
            testing = false
            // Say why it did not pass (no password set, cancelled, locked out) rather than one vague line.
            notice = result == .success ? .success("Authentication succeeded.")
                : .failure(result.failureMessage ?? "Authentication failed.")
        }
    }
}
