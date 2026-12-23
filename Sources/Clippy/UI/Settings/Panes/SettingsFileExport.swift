import AppKit
import UniformTypeIdentifiers

/// Save and open panel scaffolds and the file exports behind the History and Backup & Data panes.
/// Each function returns the result line to show, or nil when the user cancelled (the prior message stays).
@MainActor
enum SettingsFileExport {
    /// Shared NSSavePanel scaffold.
    static func runSavePanel(name: String, types: [UTType], _ body: (URL) throws -> String) -> String? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { return try body(url) } catch { return "Export failed: \(error.localizedDescription)" }
    }

    /// Shared NSOpenPanel scaffold. Same cancel semantics as `runSavePanel`.
    static func runOpenPanel(types: [UTType], _ body: (URL) throws -> String) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { return try body(url) } catch { return "Import failed: \(error.localizedDescription)" }
    }

    /// Exports categories and pinned clips as clippy.toml.
    static func exportTOML() -> String? {
        runSavePanel(name: "clippy.toml", types: [UTType(filenameExtension: "toml") ?? .plainText]) { url in
            let toml = try ClippyArchive.exportTOML(from: ClipDatabase.shared)
            try toml.write(to: url, atomically: true, encoding: .utf8)
            return "Exported categories and pinned clips to \(url.lastPathComponent)."
        }
    }

    /// Imports a clippy.toml (adds and updates, never clears).
    static func importTOML() -> String? {
        runOpenPanel(types: [UTType(filenameExtension: "toml") ?? .plainText, .plainText, .text]) { url in
            let text = try String(contentsOf: url, encoding: .utf8)
            let summary = try ClippyArchive.importTOML(text, into: ClipDatabase.shared)
            var message = "Imported \(CopyFormat.counted(summary.categories, "category", plural: "categories")) and \(CopyFormat.counted(summary.clips, "clip"))."
            if summary.skippedImages > 0 {
                message += " " + CountCopy.skippedImages(summary.skippedImages)
            }
            return message
        }
    }

    /// Exports the whole history as readable JSON.
    static func exportJSON() -> String? {
        struct ExportClip: Encodable {
            let text: String
            let kind: String
            let mediaFile: String?
            let sourceApp: String?
            let sourceBundleID: String?
            let createdAt: Date
            let categories: [String]
        }
        struct ExportDocument: Encodable {
            let note: String
            let clips: [ExportClip]
        }

        return runSavePanel(name: "clippy-export.json", types: [.json]) { url in
            let database = ClipDatabase.shared
            let categories = try database.categories()
            let membership = try database.membershipMap()
            let nameByID = Dictionary(
                uniqueKeysWithValues: categories.compactMap { category in
                    category.id.map { ($0, category.name) }
                }
            )
            let clips = try database.allClips().map { clip in
                ExportClip(
                    text: clip.contentText,
                    kind: clip.contentKind.rawValue,
                    mediaFile: clip.mediaFilename.map { database.media.url(for: $0).path },
                    sourceApp: clip.sourceAppName,
                    sourceBundleID: clip.sourceAppBundleID,
                    createdAt: clip.createdAt,
                    categories: (clip.id.flatMap { membership[$0] } ?? [])
                        .compactMap { nameByID[$0] }
                        .sorted()
                )
            }
            let document = ExportDocument(
                note: HistoryEncryption.isActive
                    ? "Image clips reference files that are encrypted on this Mac. Export an archive to get readable copies."
                    : "Image clips reference PNG files under the Clippy media folder; copy them separately if you need a portable backup.",
                clips: clips
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(document).write(to: url)
            return "Exported \(CopyFormat.counted(clips.count, "clip")) to \(url.lastPathComponent)."
        }
    }
}
