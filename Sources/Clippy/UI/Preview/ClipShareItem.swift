import SwiftUI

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

/// The inspector's Share button: the system share picker (Messages, Mail, AirDrop, Notes...).
struct ClipShareButton: View {
    let item: ClipShareItem

    var body: some View {
        Group {
            switch item {
            case .text(let text):
                ShareLink(item: text) { icon }
            case .file(let url):
                ShareLink(item: url) { icon }
            }
        }
        .buttonStyle(.glass)
        // Plain glass like Quick Look: the accent tint is for Paste, the one primary action.
        .tint(nil)
        .help("Share")
        .accessibilityLabel("Share selected clip")
    }

    private var icon: some View {
        Image(systemName: "square.and.arrow.up")
            .frame(width: 20)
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
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }
}
