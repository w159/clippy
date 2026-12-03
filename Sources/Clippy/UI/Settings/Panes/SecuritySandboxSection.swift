import SwiftUI

/// Script sandbox availability and how many of your scripts run sandboxed.
struct SecuritySandboxSection: View {
    @Environment(\.clippyTokens) private var tokens
    /// nil until the first activation loads it (the probe runs off the main thread, never in the initializer).
    @State private var sandbox: SandboxAvailability?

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
                if let sandbox {
                    Image(systemName: sandbox.isAvailable ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(sandbox.isAvailable ? tokens.success : tokens.warning)
                        .accessibilityLabel(sandbox.isAvailable ? "Available" : "Unavailable")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            SettingsRow(title: "Sandboxed scripts", detail: Text("\(scriptSandboxCount.enabled) of \(scriptSandboxCount.total) scripts")) {
                Button("Recheck") {
                    SandboxRunner.resetCache()
                    Task { sandbox = await Self.probe() }
                }
            }
        }
        .settingsPaneTask { sandbox = await Self.probe() }
    }

    private static func probe() async -> SandboxAvailability {
        await Task.detached(priority: .utility) { SandboxRunner.preflight() }.value
    }

    private var sandboxDetail: String {
        switch sandbox {
        case nil: return "Checking sandbox-exec..."
        case .unavailable(let reason)?: return reason
        case .available?: return "sandbox-exec is available."
        }
    }
}
