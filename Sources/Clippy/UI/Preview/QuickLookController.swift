import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// `QLPreviewItem` wrapper for one materialized temp file.
final class ClipQuickLookItem: NSObject, QLPreviewItem, Sendable {
    let url: URL
    let title: String

    /// Wraps a temp file URL.
    init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    /// QLPreviewItem: file URL.
    var previewItemURL: URL? { url }
    /// QLPreviewItem: title.
    var previewItemTitle: String? { title }
}

/// Where Space sends a clip.
enum QuickLookRoute: Equatable {
    case imageViewer, quickLook, textSheet

    /// Image clips and file clips whose file is an image go to the image app: `QLPreviewPanel` hangs under the
    /// always-on-top non-activating clip panel. Other files keep Quick Look; text keeps the in-app sheet.
    static func route(kind: ClipContentKind, fileURL: URL?) -> QuickLookRoute {
        switch kind {
        case .image: return .imageViewer
        case .text: return .textSheet
        case .file:
            let isImage = fileURL.flatMap { UTType(filenameExtension: $0.pathExtension) }?.conforms(to: .image) == true
            return isImage ? .imageViewer : .quickLook
        }
    }
}

/// Space-bar Quick Look (LAY-11). Image clips (and image files) open in the user's image app via `ImageViewer`;
/// other file clips open `QLPreviewPanel` on a 0600 temp copy that is removed when the panel closes; text clips
/// open an in-app large preview window. Sensitive clips do nothing.
@MainActor
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    /// Shared instance.
    static let shared = QuickLookController()

    private let temp = QuickLookTempFiles()
    private var items: [ClipQuickLookItem] = []
    private var textWindow: NSWindow?
    /// The window that was key when the preview opened; key goes back to it on close.
    private weak var returnWindow: NSWindow?

    /// Opens the preview for the clip, or closes it when already open.
    func toggle(for clip: Clip) {
        if isVisible { close(); return }
        guard !CardSensitivity.isSensitive(clip) else { return }
        let url = clip.contentKind == .file ? ClipCardView.previewURL(for: clip) : nil
        switch QuickLookRoute.route(kind: clip.contentKind, fileURL: url) {
        case .imageViewer:
            if let url { ImageViewer.openFile(url, clipID: clip.id, title: clip.displayTitle) } else { ImageViewer.open(clip) }
        case .quickLook:
            returnWindow = NSApp.keyWindow
            openPanel(for: clip)
        case .textSheet:
            returnWindow = NSApp.keyWindow
            openTextSheet(for: clip)
        }
    }

    /// True while either surface is showing.
    var isVisible: Bool { (QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible) || textWindow?.isVisible == true }

    /// Closes any open preview and removes temp files.
    func close() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().dataSource === self { QLPreviewPanel.shared().orderOut(nil) }
        textWindow?.close()
        textWindow = nil
        release()
        if let returnWindow, returnWindow.isVisible { returnWindow.makeKey() }
        returnWindow = nil
        PanelFocusRequest.shared.requestList()
    }

    private func openPanel(for clip: Clip) {
        guard let source = ClipCardView.previewURL(for: clip),
              let copy = try? temp.materialize(copyOf: source) else { return }
        items = [ClipQuickLookItem(url: copy, title: clip.displayTitle)]
        let panel = QLPreviewPanel.shared()!
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        // Above the clip panel (.statusBar when always on top), or QL opens behind it and focus is stranded.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.makeKeyAndOrderFront(nil)
        // If QL cannot take key within one run-loop turn, close it so keyboard focus returns to the clip panel.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible, !panel.isKeyWindow else { return }
            self.close()
        }
    }

    private func openTextSheet(for clip: Clip) {
        let item = ClipPreviewProvider.item(for: clip, lineLimit: .max)
        let view = QuickLookTextSheet(item: item, title: clip.displayTitle) { [weak self] in self?.close() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = clip.displayTitle
        window.contentView = NSHostingView(rootView: view.clippyDesignSystem())
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        textWindow = window
    }

    private func release() {
        items = []
        temp.cleanUp()
    }

    // MARK: QLPreviewPanelDataSource / Delegate

    /// Item count for the panel.
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { MainActor.assumeIsolated { items.count } }

    /// Item at index.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { items[index] }
    }

    /// Cleans temp files once the panel is dismissed.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown, event.keyCode == 53 || event.keyCode == 49 {
            MainActor.assumeIsolated { close() }
            return true
        }
        return false
    }
}

/// Large in-app preview for text clips.
struct QuickLookTextSheet: View {
    @Environment(\.clippyTokens) private var tokens
    let item: ClipPreviewItem
    let title: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView { ClipPreviewView(item: item, lineLimit: nil).padding(tokens.metrics.space.four) }
            Divider()
            HStack {
                Text(item.kindLabel).font(.caption).foregroundStyle(tokens.textSecondary)
                Spacer()
                Button("Close", action: onClose).keyboardShortcut(.cancelAction)
            }.padding(tokens.metrics.space.two)
        }
        .background(tokens.surface)
        .frame(minWidth: 480, minHeight: 320)
    }
}
