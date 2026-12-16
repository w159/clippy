import SwiftUI

/// Footer note while capture is paused: "Paused until 3:45 PM" and a Resume button, so a pause started
/// from the menu bar is visible where clips are, and ends in one click. Reads only `CapturePause`, so a
/// pause change re-renders this badge alone.
struct CapturePauseFooterBadge: View {
    @Environment(\.clippyTokens) private var tokens
    private let pause = CapturePause.shared

    var body: some View {
        if pause.isPaused {
            HStack(spacing: tokens.metrics.space.one) {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(tokens.warning)
                    .accessibilityHidden(true)
                Text(pause.statusText)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                Button("Resume") { pause.resume() }
                    .buttonStyle(.link)
                    .font(.caption.weight(.semibold))
                    .help("Resume capturing copies")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(pause.statusText)
        }
    }
}
