import SwiftUI

// The parts of a `ClipRowView` that change when the cursor lands on it or leaves it. Each reads the row's
// `RowSelectionFlags` in its own `body`, so an arrow press redraws these four small views on two rows instead of
// re-running both rows' text, icons, metadata and accessibility actions.

/// The fill behind a row: selected, hovered, or nothing.
struct RowSelectionFill: View {
    @Environment(\.clippyTokens) private var tokens
    let rowState: RowSelectionFlags
    let isHovering: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: ClipRowView.rowRadius, style: .continuous).fill(color)
    }

    private var color: Color {
        if rowState.isSelected { return tokens.accent.opacity(0.18) }
        return isHovering ? tokens.textPrimary.opacity(0.06) : .clear
    }
}

/// The accent outline of a selected row.
struct RowSelectionStroke: View {
    @Environment(\.clippyTokens) private var tokens
    let rowState: RowSelectionFlags

    var body: some View {
        RoundedRectangle(cornerRadius: ClipRowView.rowRadius, style: .continuous)
            .strokeBorder(tokens.accent.opacity(0.7), lineWidth: rowState.isSelected ? 1.5 : 0)
    }
}

/// The kind symbol on its tile: tinted by kind, filled with the kind color when the row is selected.
/// Sensitive stays neutral.
struct RowKindTile: View {
    @Environment(\.clippyTokens) private var tokens
    let rowState: RowSelectionFlags
    let symbol: String
    let hue: Color
    /// Symbol color on a filled tile.
    let onHue: Color
    let isSensitive: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(fill)
            .frame(width: 28, height: 28)
            .overlay {
                Image(systemName: symbol)
                    .font(.callout.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(symbolColor)
            }
    }

    private var fill: Color {
        if isSensitive { return tokens.surfaceInset }
        return rowState.isSelected ? hue : hue.opacity(0.16)
    }

    private var symbolColor: Color {
        if isSensitive { return tokens.textSecondary }
        return rowState.isSelected ? onHue : hue
    }
}
