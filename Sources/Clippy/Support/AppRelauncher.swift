import AppKit

/// Quits Clippy and opens it again.
@MainActor
enum AppRelauncher {
    /// `onCancelled` runs when the user kept Clippy open (unsaved edits).
    static func relaunch(onCancelled: () -> Void) {
        let bundle = Bundle.main.bundleURL
        var running: Process?
        // Unbundled development builds just quit.
        if bundle.pathExtension == "app" {
            let process = helper(waitingFor: ProcessInfo.processInfo.processIdentifier, toOpen: bundle)
            do { try process.run() } catch {
                ClippyLog.error("Could not start the relaunch helper: \(error)", category: ClippyLog.lifecycle)
            }
            running = process
        }
        NSApp.terminate(nil)
        // terminate only returns when quitting was cancelled.
        if running?.isRunning == true { running?.terminate() }
        onCancelled()
    }

    /// A process that opens `bundle` once `pid` is gone: two copies of Clippy must never share
    /// the database while it is being converted.
    static func helper(waitingFor pid: Int32, toOpen bundle: URL, opener: String = "/usr/bin/open") -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec \"$3\" \"$2\"",
                             "clippy-relaunch", String(pid), bundle.path, opener]
        return process
    }
}
