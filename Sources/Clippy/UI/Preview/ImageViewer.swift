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
/// The app gets a 0600 copy, never the media-store original, so edits there cannot corrupt history.
@MainActor
enum ImageViewer {
    /// Called before the app opens, so the always-on-top panel does not cover the image window.
    static var onWillOpen: (() -> Void)?

    nonisolated static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClippyImages", isDirectory: true)

    /// Copies the clip's image out and opens it. No-op for sensitive or missing images.
    static func open(_ clip: Clip) {
        guard let source = ClipCardView.previewURL(for: clip) else { return }
        openFile(source, clipID: clip.id, title: clip.displayTitle)
    }

    /// Exports a 0600 copy of any image file and opens it in the chosen image app.
    static func openFile(_ source: URL, clipID: Int64?, title: String) {
        let target: URL
        do { target = try exportCopy(of: source, clipID: clipID, title: title) } catch {
            ClippyLog.error("open image: cannot export copy: \(error)", category: ClippyLog.storage)
            return
        }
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
        try fm.copyItem(at: source, to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return target
    }

    /// Removes exported copies (app quit): clipboard images should not outlive the session on disk.
    static func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }
}
