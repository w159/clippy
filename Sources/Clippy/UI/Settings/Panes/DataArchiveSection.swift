import AppKit
import SwiftUI

/// The single home for exports: ClippyArchive package export and import with a result summary,
/// the JSON history export, and a shortcut to the database file.
struct DataArchiveSection: View {
    @Binding var notice: PaneNotice?
    @State private var busy = false
    @State private var summary: String?
    @State private var jsonResult: String?

    /// Creates the section.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    var body: some View {
        PaneSection("Import and export", footer: "An archive is a folder with a readable manifest and your media. Importing adds clips; it does not replace history.") {
            SettingsRow(title: "Export archive", detail: Text(summary ?? "Saves categories and clips as a .\(ClippyArchive.packageExtension) package.")) {
                Button("Export\u{2026}") { exportArchive() }.disabled(busy)
            }
            SettingsRow(title: "Import archive") {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Button("Import\u{2026}") { importArchive() }.disabled(busy)
                }
            }
            SettingsRow(title: "Export history", detail: Text(jsonResult ?? "A readable JSON file of every clip with its categories.")) {
                Button("Export as JSON\u{2026}") { if let result = SettingsFileExport.exportJSON() { jsonResult = result } }
            }
            .settingsRow("integrations.history")
            if HistoryEncryption.isActive {
                SettingsStatusLine(kind: .warning, text: "Exported files are not encrypted, so other Macs and apps can read them.")
            }
            SettingsRow(title: "Database", detail: Text(HistoryEncryption.isActive
                ? "Everything is stored locally in an encrypted SQLite file."
                : "Everything is stored locally in a SQLite file you can inspect or back up.")) {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([ClipDatabase.shared.databaseURL])
                }
            }
        }
    }

    private func exportArchive() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Clippy.\(ClippyArchive.packageExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            let result = await Task.detached { Result { try ClippyArchive.exportPackage(from: ClipDatabase.shared, to: url) } }.value
            busy = false
            switch result {
            case .success(let done):
                summary = "Exported \(CopyFormat.counted(done.clips, "clip")) in \(CopyFormat.counted(done.categories, "category", plural: "categories")) (\(CopyFormat.counted(done.mediaFiles, "media file")))."
                notice = .success(summary ?? "Exported.")
            case .failure: notice = .failure("Export failed.")
            }
        }
    }

    private func importArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.message = "Choose a Clippy archive package"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            let result = await Task.detached { Result { try ClippyArchive.importPackage(at: url, into: ClipDatabase.shared) } }.value
            busy = false
            switch result {
            case .success(let done):
                let skipped = done.skippedImages + done.skippedFiles
                summary = "Imported \(CopyFormat.counted(done.clips, "clip")) in \(CopyFormat.counted(done.categories, "category", plural: "categories"))" + (skipped > 0 ? "; \(skipped) skipped." : ".")
                notice = .success(summary ?? "Imported.")
            case .failure(let error): notice = .failure("Import failed: \(error.localizedDescription)")
            }
        }
    }
}
