import AppKit
import SwiftUI

/// Decides, from font line heights alone, whether a list row is exactly its density's height.
///
/// The history `LazyVStack` asks each row for its height, at an open-ended height, before it places the row, and
/// a row that is measured lays out its whole text stack to answer. That was the largest single cost of an arrow
/// press (`StackPlacement.measureBackwards` in the CI profile). A row whose text fits its density's height can
/// answer without looking inside, so it is laid out once, when it is placed.
struct RowHeightMetrics: Equatable {
    /// Line height of the row's title in the user's font and size.
    let bodyLine: CGFloat
    /// Line height of the `.caption` metadata line.
    let captionLine: CGFloat

    /// `ClippyBadge`: a caption line with 4 pt above and below.
    private var badge: CGFloat { captionLine + 8 }
    /// Gap between the two lines of a comfortable row (`ClipRowView`'s text stack).
    static let lineGap: CGFloat = 1
    static let comfortablePadding: CGFloat = 3
    static let compactPadding: CGFloat = 2

    init(bodyLine: CGFloat, captionLine: CGFloat) {
        self.bodyLine = bodyLine
        self.captionLine = captionLine
    }

    @MainActor
    init(settings: AppSettings) {
        bodyLine = Self.lineHeight(PanelTypography.nsTitleFont(settings))
        captionLine = Self.lineHeight(.preferredFont(forTextStyle: .caption1))
    }

    /// The row's exact height, or nil when its content may be taller than the density allows (a large or tall
    /// font, a badge in the second line, the rename field): that row is measured and grows, as before.
    func fixedHeight(density: ClipDensity, titleBadge: Bool, metaBadge: Bool, isRenaming: Bool) -> CGFloat? {
        guard !isRenaming else { return nil }
        let title = max(bodyLine, titleBadge ? badge : 0)
        switch density {
        case .comfortable:
            let meta = max(captionLine, metaBadge ? badge : 0)
            let height = GridMetrics.comfortableRowHeight
            return title + Self.lineGap + meta + Self.comfortablePadding * 2 <= height ? height : nil
        case .compact:
            let content = max(title, metaBadge ? badge : 0)
            let height = GridMetrics.compactRowHeight
            return content + Self.compactPadding * 2 <= height ? height : nil
        case .cards:
            return nil
        }
    }

    /// Rounded up, with the font's leading, so a font that is close to the limit is measured rather than clipped.
    private static func lineHeight(_ font: NSFont) -> CGFloat {
        (font.ascender - font.descender + max(0, font.leading)).rounded(.up)
    }
}

/// Lays out one row. With a `fixedHeight` it reports its size without measuring the row; without one it is as
/// tall as the row needs, at least `minHeight` (the same result as `.frame(minHeight:)`).
struct RowHeightLayout: Layout {
    let fixedHeight: CGFloat?
    let minHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let fixedHeight, let width = proposal.width, width.isFinite {
            return CGSize(width: width, height: fixedHeight)
        }
        let needed = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: needed.width, height: fixedHeight ?? max(minHeight, needed.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                              proposal: ProposedViewSize(bounds.size))
    }

    // The defaults for the next three merge the subviews' own values, which would lay the row out to answer.
    // Rows sit in a stack with an explicit spacing and default alignment, so nothing needs them.

    func spacing(subviews: Subviews, cache: inout ()) -> ViewSpacing { .zero }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}
