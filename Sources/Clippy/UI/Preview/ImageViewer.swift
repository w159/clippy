import AppKit
import UniformTypeIdentifiers

/// Which app opens image clips. Empty or missing means the system default for the file type
/// (Preview on a stock Mac). Stored under a `preview.` key so the Preview pane owns it.
enum ImageViewerPreference {
    static let defaultsKey = "preview.imageViewerBundleID"

    static func bundleID(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: defaultsKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func setBundleID(_ id: String?, defaults: UserDefaults = .standard) {
        if let id, !id.isEmpty { defaults.set(id, forKey: defaultsKey) } else { defaults.removeObject(forKey: defaultsKey) }
    }

    /// Installed apps that open `public.image`, sorted by name, for the Settings picker.
    @MainActor
    static func installedViewers() -> [ExternalEditorChoice] {
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: UTType.image).compactMap { url in
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return ExternalEditorChoice(bundleID: id, name: name, url: url)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Opens image clips in a real image app (Preview by default) instead of the in-panel Quick Look
/// panel, which hung the app when shown under the always-on-top, non-activating clip panel.
/// The app gets a 0600 copy, never the media-store original, so a half-written save cannot corrupt history.
/// Edits saved in that app are read back into the clip (`importEdits`).
@MainActor
enum ImageViewer {
    /// Called before the app opens, so the always-on-top panel does not cover the image window.
    static var onWillOpen: (() -> Void)?

    nonisolated static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClippyImages", isDirectory: true)

    /// Copies handed to an image app, with the modification date each had when Clippy last wrote or read it.
    struct Export {
        let url: URL
        let clipID: Int64
        var seen: Date?
    }
    private static var exports: [Int64: Export] = [:]

    /// Opens the clip's image. No-op for sensitive or missing images. A copied image *file* is the user's own
    /// document, so it opens directly, as it would from Finder.
    static func open(_ clip: Clip) {
        guard let source = ClipCardView.previewURL(for: clip) else { return }
        guard clip.contentKind == .image, let clipID = clip.id else {
            guard ProtectedFile.isSealed(source) else { return launch(source) }
            do {
                // Read-only, so the image app offers to save elsewhere: edits to this copy would be lost.
                let copy = try exportCopy(of: source, clipID: clip.id, title: clip.displayTitle)
                try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: copy.path)
                launch(copy)
            } catch {
                ClippyLog.error("open image: cannot export copy: \(error)", category: ClippyLog.storage)
            }
            return
        }
        if let export = exports[clipID], isEdited(export) {
            // Edits not read back yet: show those, do not overwrite them with the old image.
            importEdits()
            return launch(export.url)
        }
        do {
            let copy = try exportCopy(of: source, clipID: clipID, title: clip.displayTitle)
            exports[clipID] = Export(url: copy, clipID: clipID, seen: modified(copy))
            launch(copy)
        } catch {
            ClippyLog.error("open image: cannot export copy: \(error)", category: ClippyLog.storage)
        }
    }

    /// Reads images saved by the image app back into their clips. Called when the panel takes focus.
    /// ponytail: checked on focus, not watched; add a file watcher if edits must show in an open panel.
    static func importEdits() {
        for export in exports.values where isEdited(export) {
            exports[export.clipID]?.seen = modified(export.url)
            Task.detached(priority: .userInitiated) { saveEdit(export) }
        }
    }

    nonisolated static func isEdited(_ export: Export) -> Bool {
        guard let now = modified(export.url) else { return false }
        return now != export.seen
    }

    nonisolated static func modified(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    /// Stores the edited file as the clip's image. A deleted clip stays deleted; an unreadable file changes nothing.
    @discardableResult
    nonisolated static func saveEdit(_ export: Export, persistence: ClipEditorPersistence = .live) -> Bool {
        guard persistence.fetch(id: export.clipID) != nil else { return false }
        guard let data = try? Data(contentsOf: export.url), let png = MediaStore.pngData(fromEncoded: data) else {
            ClippyLog.error("open image: the edited file is not a readable image", category: ClippyLog.storage)
            return false
        }
        do {
            try persistence.saveImage(id: export.clipID, png: png, title: nil)
            return true
        } catch {
            ClippyLog.error("open image: cannot save the edit: \(error)", category: ClippyLog.storage)
            return false
        }
    }

    private static func launch(_ target: URL) {
        onWillOpen?()
        let workspace = NSWorkspace.shared
        if let id = ImageViewerPreference.bundleID(), let app = workspace.urlForApplication(withBundleIdentifier: id) {
            workspace.open([target], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            workspace.open(target)
        }
    }

    /// Writes a 0600 copy named after the clip. Reopening the same clip overwrites its copy,
    /// so the folder holds at most one file per clip.
    nonisolated static func exportCopy(of source: URL, clipID: Int64?, title: String, in directory: URL = directory) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension
        let stem = QuickLookTempFiles.safeName(String(title.prefix(40)))
        let target = directory.appendingPathComponent("\(stem)-\(clipID ?? 0).\(ext)")
        try? fm.removeItem(at: target)
        try ProtectedFile.copyReadable(source, to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return target
    }

    /// Removes exported copies (app quit): clipboard images should not outlive the session on disk.
    static func cleanUp() {
        for export in exports.values where isEdited(export) { saveEdit(export) }
        exports = [:]
        try? FileManager.default.removeItem(at: directory)
    }
}
