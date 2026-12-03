import AppKit
import SwiftUI

// The General settings pane (startup, shortcuts, menu bar icon, panel behavior, position and size, reset all).

struct GeneralSettingsTab: View {
    @Bindable private var settings = AppSettings.shared
    @Environment(\.clippyTokens) private var tokens
    @State private var launchStatus = LaunchAtLogin.status
    @State private var launchError: String?
    @State private var showResetConfirmation = false

    var body: some View {
        Form {
            startupSection
            ShortcutsSettingsSection()
            panelSection
            resetSection
            SettingsPaneActionsSection()
        }
        .formStyle(.grouped)
        // After the first frame, so the Settings window draws before this launchd query runs.
        .task { launchStatus = LaunchAtLogin.status }
        .confirmationDialog("Reset all settings to defaults?", isPresented: $showResetConfirmation, titleVisibility: .visible) {
            Button("Reset All Settings", role: .destructive) { settings.resetAllToDefaults() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This restores every Clippy setting to its default. Your API keys and clip history are not affected.")
        }
    }

    // MARK: - Sections

    private var panelSection: some View {
        Section("Panel") {
            Toggle("Hide panel when clicking away", isOn: $settings.hideOnClickAway).settingsRow("general.hideClickAway")
            Toggle("Hide panel after pasting", isOn: $settings.hideAfterPaste).settingsRow("general.hideAfterPaste")
            SettingsNote("Turn off to paste several clips without reopening the panel.")
            Toggle("Escape closes the panel", isOn: $settings.hideOnEscape).settingsRow("general.escape")
            Picker("Panel window level", selection: $settings.panelFloatLevel) {
                ForEach(PanelFloatLevel.allCases) { Text($0.label).tag($0) }
            }
            .settingsRow("general.windowLevel")
            Toggle("Pin panel open", isOn: $settings.panelPinned).settingsRow("general.pin")
            SettingsNote("When pinned, the panel ignores all auto-hide rules. Close it with the hotkey.")
            positionAndSizeRows
        }
    }

    /// Where the panel opens and how big it is; rows of the Panel section.
    @ViewBuilder
    private var positionAndSizeRows: some View {
        Picker("Open at", selection: $settings.positionMode) {
            ForEach(PanelPositionMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .settingsRow("appearance.position")
        LabeledContent("Width: \(Int(settings.panelWidth)) pt") {
            Slider(value: $settings.panelWidth, in: 300...800, step: 20).accentTint()
        }
        LabeledContent("Height: \(Int(settings.panelHeight)) pt") {
            Slider(value: $settings.panelHeight, in: 280...900, step: 20).accentTint()
        }
        Toggle("Remember last panel size", isOn: $settings.rememberPanelSize)
            .settingsRow("appearance.size")
    }

    private var resetSection: some View {
        Section {
            Button("Reset All Settings to Defaults\u{2026}", role: .destructive) { showResetConfirmation = true }
                .settingsRow("general.reset")
            SettingsNote("Restores every setting to its default. API keys in the keychain and your clip history are not affected.")
        }
    }

    private var startupSection: some View {
        Section("Startup") {
            Toggle("Launch Clippy at login", isOn: launchBinding)
                .disabled(launchStatus == .notFound)
                .settingsRow("general.launchAtLogin")
            switch launchStatus {
            case .requiresApproval:
                SettingsStatusLine(kind: .warning, text: "Needs approval in System Settings > Login Items.")
                Button("Open Login Items\u{2026}") { LaunchAtLogin.openSystemSettings() }
            case .notFound:
                SettingsNote("Available when running the bundled Clippy.app (scripts/make-app.sh).")
            case .enabled, .disabled:
                EmptyView()
            }
            if let launchError { SettingsStatusLine(kind: .failure, text: launchError) }
        }
    }

    /// Reads the live system status; writes go through `LaunchAtLogin.set`.
    private var launchBinding: Binding<Bool> {
        Binding(
            get: { launchStatus == .enabled || launchStatus == .requiresApproval },
            set: { enabled in
                do {
                    try LaunchAtLogin.set(enabled)
                    launchError = nil
                } catch {
                    launchError = "Could not update login item: \(error.localizedDescription)"
                }
                launchStatus = LaunchAtLogin.status
            }
        )
    }
}

#Preview("General") { GeneralSettingsTab().clippyDesignSystem().frame(width: 640, height: 640) }
