import SwiftUI

/// The inspector's fixed button bar: Paste (accent-filled), Quick Look and Share. Sensitive clips get Paste only.
///
/// Equatable on what it draws, not on its closures: they act on whatever clip is under the cursor when pressed, so
/// an older closure does the same thing as a new one. Without this, every arrow press handed the bar new closures
/// and SwiftUI rebuilt and laid out its glass buttons for a clip that shows the same ones.
struct InspectorActionBar: View, @MainActor Equatable {
    @Environment(\.clippyTokens) private var tokens
    let isSensitive: Bool
    let isImageLike: Bool
    let canShare: Bool
    /// One box for the column's lifetime; Share reads its item when pressed.
    let shareBox: ClipShareBox
    let onPaste: (() -> Void)?
    let onQuickLook: (() -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isSensitive == rhs.isSensitive && lhs.isImageLike == rhs.isImageLike && lhs.canShare == rhs.canShare
            && lhs.shareBox === rhs.shareBox
            && (lhs.onPaste == nil) == (rhs.onPaste == nil) && (lhs.onQuickLook == nil) == (rhs.onQuickLook == nil)
    }

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.noteInspectorBar()
        #endif
        HStack(spacing: tokens.metrics.space.two) {
            if let onPaste {
                Button(action: onPaste) {
                    // The system label color fails contrast on light accents such as gold.
                    Label("Paste", systemImage: "arrow.down.doc").symbolRenderingMode(.monochrome)
                        .foregroundStyle(tokens.onAccent).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(tokens.accent)
                .accessibilityLabel("Paste selected clip")
            }
            if let onQuickLook, !isSensitive {
                // Icon buttons beside the one labeled primary action, as in Finder's and Photos' inspectors:
                // a labeled Quick Look and Share squeezed Paste down to "P..." in a narrow column.
                Button(action: onQuickLook) {
                    Image(systemName: "eye").frame(width: 20)
                }
                .buttonStyle(.glass).tint(nil)
                .help(isImageLike ? "Open Image" : "Quick Look")
                .accessibilityLabel(isImageLike ? "Open selected image" : "Quick Look selected clip")
            }
            if canShare {
                ClipShareButton(box: shareBox)
            }
        }
    }
}
