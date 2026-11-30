import SwiftUI

/// Script sandbox availability and how many of your scripts run sandboxed.
struct SecuritySandboxSection: View {
    @Environment(\.clippyTokens) private var tokens
    @State private var sandbox = SandboxRunner.preflight()

    /// Creates the section.
    init() {}

    private var scriptSandboxCount: (enabled: Int, total: Int) {
        let flags = SandboxScriptFlags()
        let scripts = ScriptStore.shared.scripts
        return (scripts.filter { flags.isSandboxed($0.id) }.count, scripts.count)
    }

    var body: some View {
        PaneSection("Script sandbox", footer: "AI-generated code is always sandboxed. Your own scripts are sandboxed only when you turn it on per script.") {
            SettingsRow(title: "Sandbox availability", detail: Text(sandboxDetail)) {
                Image(systemName: sandbox.isAvailable ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(sandbox.isAvailable ? tokens.success : tokens.warning)
                    .accessibilityLabel(sandbox.isAvailable ? "Available" : "Unavailable")
            }
            SettingsRow(title: "Sandboxed scripts", detail: Text("\(scriptSandboxCount.enabled) of \(scriptSandboxCount.total) scripts")) {
                Button("Recheck") { SandboxRunner.resetCache(); sandbox = SandboxRunner.preflight() }
            }
        }
    }

    private var sandboxDetail: String {
        if case .unavailable(let reason) = sandbox { return reason }
        return "sandbox-exec is available."
    }
}
