import SwiftUI
import AppKit

/// The panel's single 44pt top row: section title and count on the left, the search
/// field filling the middle, sidebar / pin / more / close controls on the right. The whole
/// strip is a window drag region (PNL-01); only the field and the controls are hit-testable.
struct PanelHeaderView<Search: View>: View {
    /// Title of the pane being shown (section title).
    var sectionTitle: String = ""
    /// Number of clips in the pane; nil hides the count.
    var clipCount: Int?
    let isPinned: Bool
    let onTogglePin: () -> Void
    let onToggleSidebar: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void
    /// The search field shown between title and controls; empty for panes without search.
    private let search: Search

    @Bindable private var grid = GridPreferences.shared
    @Environment(\.clippyTokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let settings = AppSettings.shared

    /// Creates the header; `search` is the field that fills the middle of the row.
    init(
        sectionTitle: String = "", clipCount: Int? = nil, isPinned: Bool,
        onTogglePin: @escaping () -> Void, onToggleSidebar: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void, onClose: @escaping () -> Void,
        @ViewBuilder search: () -> Search
    ) {
        self.sectionTitle = sectionTitle
        self.clipCount = clipCount
        self.isPinned = isPinned
        self.onTogglePin = onTogglePin
        self.onToggleSidebar = onToggleSidebar
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        self.search = search()
    }

    var body: some View {
        // Spacing below the gaps between the field, the toolbar and Close keeps their glass apart:
        // shapes closer than the container spacing melt into one blob.
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                sectionLabel
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                if Search.self == EmptyView.self {
                    Spacer(minLength: 0)
                } else {
                    search
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .layoutProbe("search")
                        .frame(minWidth: 120, maxWidth: .infinity)
                }
                toolbar
                IconButton("xmark", label: "Close", glass: true, action: onClose)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: PanelLayout.headerHeight)
        .layoutProbe("header")
        // Any area not covered by a control starts a window drag.
        .background(WindowDragRegion())
    }

    /// Sidebar, pin and the overflow menu as one glass capsule (a macOS toolbar group), so the three
    /// read as one control instead of three bubbles running into each other.
    private var toolbar: some View {
        HStack(spacing: 0) {
            toolbarButton(isSidebarSymbol: true)
            toolbarButton(isSidebarSymbol: false)
                .accessibilityValue(isPinned ? "pinned" : "not pinned")
                .accessibilityHint("Keeps the panel visible when you click elsewhere.")
            overflowMenu
        }
        .padding(.horizontal, 2)
        .frame(height: 26)
        .glassEffect(.regular, in: Capsule())
        .layoutProbe("toolbar")
    }

    private func toolbarButton(isSidebarSymbol: Bool) -> some View {
        Group {
            if isSidebarSymbol {
                IconButton("sidebar.left", label: "Toggle sidebar", help: "Show or hide the sidebar", action: onToggleSidebar)
            } else {
                IconButton(isPinned ? "pin.fill" : "pin", label: isPinned ? "Unpin panel" : "Pin panel",
                           help: isPinned ? "Unpin panel" : "Pin panel", state: isPinned ? .selected : .rest,
                           action: onTogglePin)
            }
        }
        .frame(width: 28)
    }

    /// Section title with the clip count, e.g. "History  128".
    @ViewBuilder
    private var sectionLabel: some View {
        if !sectionTitle.isEmpty {
            Text(sectionTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .allowsHitTesting(false)
            if let clipCount {
                Text("\(clipCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
                    .accessibilityLabel(CopyFormat.counted(clipCount, "clip"))
            }
        }
    }

    /// Secondary controls (density, columns, settings) behind one overflow button;
    /// density writes `GridPreferences.shared`.
    private var overflowMenu: some View {
        Menu {
            Picker("Density", selection: $grid.density) {
                ForEach(ClipDensity.allCases, id: \.self) { density in
                    Label(density.title, systemImage: density.symbolName).tag(density)
                }
            }
            if grid.density == .cards {
                Divider()
                columnButton("Auto Columns", mode: .auto)
                ForEach(1...4, id: \.self) { count in
                    columnButton("\(count) \(count == 1 ? "Column" : "Columns")", mode: .fixed(count))
                }
            }
            Divider()
            Button("Settings\u{2026}", systemImage: "gearshape", action: onOpenSettings)
        } label: {
            Image(systemName: "ellipsis")
                .font(.callout.weight(.medium))
                .foregroundStyle(tokens.textPrimary)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Density, columns and settings")
        .accessibilityLabel("More")
        .accessibilityHint("Density, columns and settings.")
    }

    private func columnButton(_ title: String, mode: GridColumnMode) -> some View {
        Button {
            grid.columnMode = mode
        } label: {
            if grid.columnMode == mode {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

extension PanelHeaderView where Search == EmptyView {
    /// Header for panes without a search field.
    init(
        sectionTitle: String = "", clipCount: Int? = nil, isPinned: Bool,
        onTogglePin: @escaping () -> Void, onToggleSidebar: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        self.init(sectionTitle: sectionTitle, clipCount: clipCount, isPinned: isPinned, onTogglePin: onTogglePin,
                  onToggleSidebar: onToggleSidebar, onOpenSettings: onOpenSettings, onClose: onClose) { EmptyView() }
    }
}
