import SwiftUI

/// Privacy & Security settings: app lock, encryption, managed status, sensitive content, script sandbox, audit log.
struct SecuritySettingsPane: View {
    @State private var notice: PaneNotice?

    /// Creates the pane.
    init() {}

    var body: some View {
        PaneScroll(title: "Privacy & Security", notice: $notice) {
            SecurityAppLockSection(notice: $notice)
            SecurityEncryptionSection(notice: $notice)
            SecurityManagedSection()
            SecuritySensitiveSection(notice: $notice)
            SecuritySandboxSection()
            SecurityAuditSection(notice: $notice)
        }
    }
}

#Preview("Security settings") {
    SecuritySettingsPane().frame(width: 640, height: 800)
}
