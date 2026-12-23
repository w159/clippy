import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the Share button hands to the system share sheet for a clip: its text, or the file behind an
/// image or file clip. Sensitive clips are never shared (callers check before asking).
enum ClipShareItem: Equatable {
    case text(String)
    case file(URL)

    /// Nil when there is nothing to share (blank text, a missing file). Runs in the inspector's body on
    /// every cursor move, so the blank check stops at the first visible character instead of trimming a copy.
    static func make(clip: Clip, item: ClipPreviewItem) -> ClipShareItem? {
        switch item {
        case .masked:
            return nil
        case .image(let url, _, _):
            guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
            return .file(url)
        case .file(let path, _):
            return FileManager.default.fileExists(atPath: path) ? .file(URL(fileURLWithPath: path)) : nil
        default:
            let text = clip.contentText
            return text.contains(where: { !$0.isWhitespace }) ? .text(text) : nil
        }
    }

    /// The share item for a clip in a context menu, where no preview item is built.
    static func make(clip: Clip, mediaURL: URL?) -> ClipShareItem? {
        switch clip.contentKind {
        case .image:
            guard let mediaURL, FileManager.default.fileExists(atPath: mediaURL.path) else { return nil }
            return .file(mediaURL)
        case .file:
            guard let path = clip.filePath, FileManager.default.fileExists(atPath: path) else { return nil }
            return .file(URL(fileURLWithPath: path))
        case .text:
            let text = clip.contentText
            return text.contains(where: { !$0.isWhitespace }) ? .text(text) : nil
        }
    }
}

/// The clip the inspector's Share button shares. The preview column keeps one box and sets its item on each
/// render; the box is a plain class (not observed), so the button's input is the same reference on every cursor
/// move and SwiftUI skips the button entirely. Only a press reads the item.
@MainActor
final class ClipShareBox {
    var item: ClipShareItem?
}

/// The inspector's Share button: the system share picker (Messages, Mail, AirDrop, Notes...).
/// A plain button that builds the picker only when pressed. A `ShareLink` here was rebuilt with the new
/// clip on every cursor move, and a button that took the item itself was re-rendered on every move; both
/// showed up on each arrow press in the paired latency runs against 2.4.5.
struct ClipShareButton: View {
    let box: ClipShareBox
    @State private var anchor = ShareAnchor()

    var body: some View {
        Button {
            if let item = box.item { anchor.share(item) }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .frame(width: 20)
        }
        .buttonStyle(.glass)
        // Plain glass like Quick Look: the accent tint is for Paste, the one primary action.
        .tint(nil)
        .background(ShareAnchorView(anchor: anchor))
        .help("Share")
        .accessibilityLabel("Share selected clip")
    }
}

/// Holds the AppKit view the share picker is shown from.
@MainActor
final class ShareAnchor {
    weak var view: NSView?

    func share(_ item: ClipShareItem) {
        guard let view else { return }
        let payload: Any
        switch item {
        case .text(let text): payload = text as NSString
        case .file(let url):
            guard let readable = try? ProtectedFile.readableURL(url) else { return }
            payload = readable as NSURL
        }
        NSSharingServicePicker(items: [payload]).show(relativeTo: .zero, of: view, preferredEdge: .minY)
    }
}

/// A zero-cost view behind the Share button whose NSView anchors the picker.
private struct ShareAnchorView: NSViewRepresentable {
    let anchor: ShareAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

/// An encrypted file on its way to a share service. The readable copy is only made once a
/// service asks for the file, not each time the menu is built.
private struct SealedShareFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { item in
            SentTransferredFile(try ProtectedFile.readableURL(item.url), allowAccessingOriginalFile: false)
        }
    }
}

/// "Share" in a context menu: a submenu of the system share services.
struct ClipShareMenuItem: View {
    let item: ClipShareItem

    var body: some View {
        switch item {
        case .text(let text):
            ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
        case .file(let url):
            if HistoryEncryption.isActive, ProtectedFile.isSealed(url) {
                ShareLink(item: SealedShareFile(url: url), preview: SharePreview(url.lastPathComponent)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }
}
