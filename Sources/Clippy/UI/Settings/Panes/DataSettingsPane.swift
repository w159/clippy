import SwiftUI

/// Backup & Data settings: backups, import and export, iCloud sync, maintenance.
struct DataSettingsPane: View {
    @State private var notice: PaneNotice?

    /// Creates the pane.
    init() {}

    var body: some View {
        PaneScroll(title: "Backup & Data", notice: $notice) {
            DataBackupSection(notice: $notice)
            DataArchiveSection(notice: $notice)
            DataICloudSection()
            DataMaintenanceSection(notice: $notice)
        }
    }
}

#Preview("Backup & Data settings") {
    DataSettingsPane().frame(width: 640, height: 800)
}
