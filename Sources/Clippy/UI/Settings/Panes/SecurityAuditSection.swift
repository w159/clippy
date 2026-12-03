import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Wording for the result of an audit export; pure so it can be tested.
enum AuditExportMessage {
    /// Success when everything was exported; otherwise a warning that says how much was left out.
    static func notice(for report: AuditLog.ExportReport) -> PaneNotice {
        let exported = CountCopy.exportedEntries(report.exported)
        guard report.skippedCount > 0 else { return .success(exported) }
        var left: [String] = []
        if report.skippedLines > 0 { left.append(CopyFormat.counted(report.skippedLines, "unreadable line")) }
        if !report.unreadableFiles.isEmpty { left.append(CopyFormat.counted(report.unreadableFiles.count, "unreadable file")) }
        return PaneNotice(message: "\(exported) Skipped \(left.joined(separator: " and ")); run Verify to find them.",
                          severity: .warning)
    }
}

/// Audit log summary: entry count, tamper verification, export and reveal.
struct SecurityAuditSection: View {
    @Environment(\.clippyTokens) private var tokens
    @Binding var notice: PaneNotice?
    @State private var entryCount: Int?
    @State private var unreadableCount = 0
    @State private var verification: AuditLog.VerificationReport?
    @State private var verifying = false

    /// Creates the section.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    private var entriesDetail: Text {
        guard let entryCount else { return Text("Counting\u{2026}") }
        // A partial read must not look like the whole log.
        return unreadableCount > 0 ? Text("\(entryCount) recorded, \(unreadableCount) unreadable") : Text("\(entryCount) recorded")
    }

    var body: some View {
        PaneSection("Audit log", footer: "A hash-chained record of deletes, exports and rule runs. It never stores clip content.") {
            SettingsRow(title: "Entries", detail: entriesDetail) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AuditLog.shared.directory]) }
            }
            SettingsRow(title: "Verify integrity", detail: verificationText) {
                Button(verifying ? "Verifying\u{2026}" : "Verify") { verify() }.disabled(verifying)
            }
            SettingsRow(title: "Export") {
                HStack {
                    Button("JSON\u{2026}") { export(.json) }
                    Button("CSV\u{2026}") { export(.csv) }
                }
            }
        }
        .settingsPaneTask {
            let counts = await Task.detached { () -> (Int, Int) in
                let read = AuditLog.shared.readAll()
                return (read.entries.count, read.skippedCount)
            }.value
            entryCount = counts.0
            unreadableCount = counts.1
        }
    }

    private var verificationText: Text {
        guard let report = verification else { return Text("Checks every entry's hash chain for tampering.") }
        if report.isValid { return Text(CountCopy.tamperingNotFound(entries: report.entriesChecked, files: report.filesChecked)) }
        return Text("Tampering detected: \(report.failures.count) problem\(report.failures.count == 1 ? "" : "s") in \(CopyFormat.counted(Set(report.failures.map(\.file)).count, "file")).")
            .foregroundStyle(tokens.danger)
    }

    private func verify() {
        verifying = true
        Task {
            let report = await Task.detached { AuditLog.shared.verify() }.value
            verification = report
            verifying = false
            notice = report.isValid ? .success("Audit log verified.") : .failure("Audit log failed verification.")
        }
    }

    private func export(_ format: AuditLog.ExportFormat) {
        let panel = NSSavePanel()
        let isJSON = format == .json
        panel.allowedContentTypes = [isJSON ? .json : .commaSeparatedText]
        panel.nameFieldStringValue = isJSON ? "clippy-audit.json" : "clippy-audit.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let report = try AuditLog.shared.exportReport(to: url, format: format)
            // "Exported N" alone hid entries that could not be decoded; say how many were left out.
            notice = AuditExportMessage.notice(for: report)
        } catch {
            notice = .failure("Export failed.")
        }
    }
}
