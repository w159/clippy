import AppKit

/// Quits Clippy and opens it again.
@MainActor
enum AppRelauncher {
    /// `onCancelled` runs when the user kept Clippy open (unsaved edits).
    static func relaunch(onCancelled: () -> Void) {
        let bundle = Bundle.main.bundleURL
        var helper: Process?
        // Unbundled development builds just quit.
        if bundle.pathExtension == "app" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            // Waits until this process is gone: two copies must never share the database here.
            process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$2\"",
                                 "clippy-relaunch", String(ProcessInfo.processInfo.processIdentifier), bundle.path]
            do { try process.run() } catch {
                ClippyLog.error("Could not start the relaunch helper: \(error)", category: ClippyLog.lifecycle)
            }
            helper = process
        }
        NSApp.terminate(nil)
        // terminate only returns when quitting was cancelled.
        if helper?.isRunning == true { helper?.terminate() }
        onCancelled()
    }
}
