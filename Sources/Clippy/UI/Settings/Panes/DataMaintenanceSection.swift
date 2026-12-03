import SwiftUI

/// Words and state for the orphaned-media rows; pure so scan and sweep failures can be tested.
enum OrphanMediaOutcome {
    struct Update {
        /// Orphans still believed to exist (drives the Remove button).
        var count: Int
        var text: String
        var notice: PaneNotice?
    }

    static func describe(_ report: OrphanMediaReport) -> String {
        "\(report.orphanedFiles.count) orphaned (\(PaneFormat.bytes(report.orphanedBytes))), \(report.missingFiles.count) missing on disk."
    }

    static func afterScan(_ result: Result<OrphanMediaReport, Error>, previousCount: Int) -> Update {
        switch result {
        case .success(let report):
            return Update(count: report.orphanedFiles.count, text: describe(report), notice: nil)
        case .failure(let error):
            // The cause is shown instead of a bare "Scan failed."; the old count stays.
            let text = "Scan failed: \(error.localizedDescription)"
            return Update(count: previousCount, text: text, notice: .failure(text))
        }
    }

    static func afterSweep(_ result: Result<OrphanMediaReport, Error>, previousCount: Int) -> Update {
        switch result {
        case .success(let report):
            let text = "Removed \(CopyFormat.counted(report.removedCount, "file"))."
            return Update(count: 0, text: text, notice: .success(text))
        case .failure(let error):
            // A failed sweep removed nothing, so the orphans are still there: do not reset the count to 0.
            let text = "Sweep failed: \(error.localizedDescription)"
            return Update(count: previousCount, text: text, notice: .failure(text))
        }
    }
}

/// Integrity check, VACUUM with size delta, and orphaned media report and sweep.
struct DataMaintenanceSection: View {
    @Binding var notice: PaneNotice?
    @State private var integrityText: String?
    @State private var vacuumText: String?
    @State private var orphanText: String?
    @State private var orphanCount = 0
    @State private var busy = false
    @State private var confirmSweep = false

    /// Creates the section.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    var body: some View {
        PaneSection("Maintenance", footer: "Compacting rewrites the database file and can take a moment on large histories.") {
            SettingsRow(title: "Integrity check", detail: Text(integrityText ?? "Verifies the database structure.")) {
                Button("Check") { run { try Self.integrity() } set: { integrityText = $0 } }.disabled(busy)
            }
            SettingsRow(title: "Compact database", detail: Text(vacuumText ?? "Reclaims unused space (VACUUM).")) {
                Button("Compact") { run { try Self.vacuum() } set: { vacuumText = $0 } }.disabled(busy)
            }
            SettingsRow(title: "Orphaned media", detail: Text(orphanText ?? "Finds media files no clip uses.")) {
                HStack {
                    Button("Scan") { scan() }.disabled(busy)
                    Button("Remove\u{2026}") { confirmSweep = true }.disabled(busy || orphanCount == 0)
                }
            }
        }
        .confirmationDialog("Delete orphaned media files?", isPresented: $confirmSweep, titleVisibility: .visible) {
            Button("Delete Files", role: .destructive) { sweep() }
        } message: {
            Text("\(orphanCount) file\(orphanCount == 1 ? "" : "s") no clip references will be permanently deleted.")
        }
    }

    private nonisolated static func integrity() throws -> String {
        let report = try ClipDatabase.shared.integrityCheck()
        return report.isHealthy ? "Database is healthy." : "\(report.problems.count) problem\(report.problems.count == 1 ? "" : "s") found."
    }

    private nonisolated static func vacuum() throws -> String {
        let report = try ClipDatabase.shared.vacuum()
        return "\(PaneFormat.bytes(report.bytesBefore)) \u{2192} \(PaneFormat.bytes(report.bytesAfter)), reclaimed \(PaneFormat.bytes(report.reclaimed))."
    }

    private func run(_ work: @escaping @Sendable () throws -> String, set: @escaping (String) -> Void) {
        busy = true
        Task {
            let text = await Task.detached { () -> String in
                do { return try work() } catch { return "Failed: \(error.localizedDescription)" }
            }.value
            set(text)
            busy = false
        }
    }

    private func scan() {
        busy = true
        let previous = orphanCount
        Task {
            let result = await Task.detached { () -> Result<OrphanMediaReport, Error> in
                Result { try ClipDatabase.shared.orphanMediaReport() }
            }.value
            busy = false
            apply(OrphanMediaOutcome.afterScan(result, previousCount: previous))
        }
    }

    private func sweep() {
        busy = true
        let previous = orphanCount
        Task {
            let result = await Task.detached { () -> Result<OrphanMediaReport, Error> in
                Result { try ClipDatabase.shared.orphanMediaReport(remove: true) }
            }.value
            busy = false
            apply(OrphanMediaOutcome.afterSweep(result, previousCount: previous))
        }
    }

    private func apply(_ update: OrphanMediaOutcome.Update) {
        orphanCount = update.count
        orphanText = update.text
        if let message = update.notice { notice = message }
    }
}
