import SwiftUI

// The colored rounded-square symbol tile shown beside each pane name, as in System Settings.

extension SettingsPaneID {
    /// Tile fill. System palette colors so the tiles adapt to light and dark.
    var tileColor: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .blue
        case .paste: return .indigo
        case .capture: return .orange
        case .history: return .teal
        case .data: return .brown
        case .snippets: return .pink
        case .editor: return .cyan
        case .ai: return .purple
        case .intelligence: return .mint
        case .security: return .red
        case .integrations: return .green
        case .scripts: return .yellow
        case .about: return .blue
        }
    }
}

/// A 20 pt rounded square with a white symbol on the pane color.
struct SettingsSidebarTile: View {
    let pane: SettingsPaneID

    var body: some View {
        Image(systemName: pane.icon)
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(pane.tileColor.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }
}
