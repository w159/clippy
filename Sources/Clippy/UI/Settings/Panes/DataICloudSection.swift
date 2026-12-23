import AppKit
import SwiftUI

/// iCloud sync: the toggle, availability, sync now and the current status. The single home for iCloud sync.
struct DataICloudSection: View {
    @Bindable private var settings = AppSettings.shared
    private let cloud = ICloudSyncService.shared
    @Environment(\.clippyTokens) private var tokens

    /// True when the iCloud service has reported a sync write failure. The service surfaces failures by
    /// setting `status` to a "Sync failed:" string, so match that prefix rather than adding a property to it.
    private var syncStatusFailed: Bool {
        cloud.isAvailable && cloud.status.hasPrefix("Sync failed")
    }

    /// SET-04: the toggle is disabled with an explanation when iCloud Drive is off.
    var body: some View {
        Section("iCloud sync") {
            Toggle("Sync clips and categories through iCloud Drive", isOn: $settings.iCloudSyncEnabled)
                .settingsManaged(AppSettings.Keys.iCloudSyncEnabled)
                .disabled(!cloud.isAvailable)
                .settingsRow("integrations.icloud")
                .onChange(of: settings.iCloudSyncEnabled) { _, enabled in
                    if enabled { ICloudSyncService.shared.startIfEnabled() }
                }
            if !cloud.isAvailable {
                SettingsStatusLine(kind: .warning, text: "iCloud Drive is off on this Mac, so sync is unavailable.")
                Button("Open iCloud Settings\u{2026}") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                HStack {
                    Button(cloud.syncing ? "Syncing..." : "Sync now") { Task { await ICloudSyncService.shared.sync() } }
                        .disabled(!settings.iCloudSyncEnabled || cloud.syncing)
                    if syncStatusFailed {
                        SettingsStatusLine(kind: .failure, text: cloud.status)
                    } else {
                        Text(cloud.status).font(.caption).foregroundStyle(tokens.textSecondary)
                    }
                }
            }
            if HistoryEncryption.isActive, settings.iCloudSyncEnabled {
                SettingsStatusLine(kind: .warning, text: "The iCloud copy is not encrypted, because your other Macs have to read it.")
            }
            SettingsNote("Writes your categories and pinned clips to an iCloud Drive file (iCloud Drive > Clippy) that your other Macs " +
                "read on sync. Non-destructive: it merges, never clears. No CloudKit, no special entitlement.")
        }
    }
}
