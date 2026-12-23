import SwiftUI

/// Privacy & Security settings: app lock, managed status, encryption, sensitive content, script sandbox, audit log.
struct SecuritySettingsPane: View {
    @State private var notice: PaneNotice?

    /// Creates the pane.
    init() {}

    var body: some View {
        PaneScroll(title: "Privacy & Security", notice: $notice) {
            SecurityAppLockSection(notice: $notice)
            SecurityEncryptionSection(notice: $notice)
            SecuritySensitiveSection(notice: $notice)
            SecuritySandboxSection()
            SecurityAuditSection(notice: $notice)
        }
    }
}

#Preview("Security settings") {
    SecuritySettingsPane().frame(width: 640, height: 800)
}
