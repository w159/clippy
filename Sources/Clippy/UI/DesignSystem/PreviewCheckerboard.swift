import SwiftUI

/// Accessibility-labeled checkerboard that makes image transparency visible.
struct PreviewCheckerboard<Content: View>: View {
    @Environment(\.clippyTokens) private var tokens
    let tileSize: CGFloat
    let content: Content

    /// Creates an alpha-preview background around the provided image content.
    init(tileSize: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.tileSize = max(2, tileSize)
        self.content = content()
    }

    /// The content decides the size and the pattern fills behind it. (A `GeometryReader` here reported 10 pt of
    /// height inside a scroll view, which drew every image in the preview column as a thin strip.)
    var body: some View {
        content.background {
            Canvas { context, size in
                var tiles = Path()
                for row in 0..<Int(ceil(size.height / tileSize)) {
                    for column in stride(from: row % 2, to: Int(ceil(size.width / tileSize)), by: 2) {
                        tiles.addRect(CGRect(x: CGFloat(column) * tileSize, y: CGFloat(row) * tileSize,
                                             width: tileSize, height: tileSize))
                    }
                }
                context.fill(tiles, with: .color(tokens.textSecondary.opacity(0.13)))
            }
            .background(tokens.surfaceInset)
            .accessibilityHidden(true)
        }
        .clipped()
    }
}
