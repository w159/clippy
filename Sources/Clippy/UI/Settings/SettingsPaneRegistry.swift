import SwiftUI

// The list of settings panes, their persisted keys (for per-pane reset and
// export/import) and the view each one instantiates.

/// Identifies one settings pane, in sidebar order.
enum SettingsPaneID: String, CaseIterable, Identifiable {
    case general, appearance, paste, capture, history, data, snippets, editor, ai, intelligence, security,
         integrations, scripts, about

    var id: String { rawValue }

    /// Pane ids that were folded into another pane, for persisted selections and `CLIPPY_SETTINGS_SECTION`.
    static let legacyRawValues: [String: SettingsPaneID] = [
        "preview": .appearance, "pasteStack": .paste, "semantic": .intelligence,
        "automation": .integrations, "ocr": .capture,
    ]

    /// Resolves a current raw value, or a legacy one to the pane that now holds its settings.
    init?(legacyRawValue raw: String) {
        if let pane = SettingsPaneID(rawValue: raw) ?? Self.legacyRawValues[raw] { self = pane } else { return nil }
    }

    /// Sidebar and header title.
    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .paste: return "Paste"
        case .capture: return "Capture"
        case .history: return "History"
        case .data: return "Backup & Data"
        case .snippets: return "Snippets"
        case .editor: return "Editor"
        case .ai: return "AI"
        case .intelligence: return "Suggestions"
        case .security: return "Privacy & Security"
        case .integrations: return "Integrations"
        case .scripts: return "Scripts"
        case .about: return "About"
        }
    }

    /// SF Symbol for the sidebar row.
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .paste: return "doc.on.clipboard.fill"
        case .capture: return "doc.on.clipboard"
        case .history: return "clock.arrow.circlepath"
        case .data: return "externaldrive"
        case .snippets: return "text.append"
        case .editor: return "square.and.pencil"
        case .ai: return "sparkles"
        case .intelligence: return "brain.head.profile"
        case .security: return "lock.shield"
        case .integrations: return "puzzlepiece.extension"
        case .scripts: return "terminal"
        case .about: return "info.circle"
        }
    }

    /// UserDefaults keys this pane owns. Drives "Reset this pane" and export/import.
    /// Panes owned by other areas list only keys registered in AppSettings/CapturePreferences.
    /// Every key a control in the pane writes must be listed here, or reset and export skip it and import rejects it.
    var keys: [String] {
        typealias Keys = AppSettings.Keys
        typealias Capture = CapturePreferences.Key
        switch self {
        case .general:
            return [Keys.hideOnClickAway, Keys.hideAfterPaste, Keys.hideOnEscape, Keys.panelFloatLevel, Keys.panelPinned,
                    Keys.positionMode, Keys.panelWidth, Keys.panelHeight, Keys.rememberPanelSize,
                    StatusItemPreferences.clickBehaviorKey]
                + HotKeyAction.allCases.flatMap { [$0.defaultsKey, $0.disabledKey] }
        case .appearance:
            return [Keys.themePreset, Keys.appearanceMode, Keys.accentTheme, Keys.panelMaterial, Keys.panelOpacity,
                    Keys.customIsDark, Keys.cardStyle, Keys.cardColorMode, Keys.cardTintStrength,
                    Keys.highContrastCardText, Keys.showAppIcons, Keys.showSectionHeaders, Keys.fontFamily,
                    Keys.fontSizeBase, GridPreferences.columnModeKey, GridPreferences.densityKey,
                    PreviewColumnPreferences.enabledKey, PreviewColumnPreferences.widthKey, LinkPreviewPreferences.enabledKey,
                    LinkPreviewPreferences.allowKey, LinkPreviewPreferences.denyKey]
                + Self.colorOverrideKeys
        case .paste:
            // The paste-stack and copy-twice-to-append controls live in this pane.
            return [Keys.pastePlainTextByDefault, Keys.movePastedItemToTop, Keys.clickCopyOnly, Keys.keystrokeSpeed,
                    Keys.keystrokeWarnThreshold, Capture.pasteProfiles] + AppendPreferences.Key.all
        case .capture:
            return [Keys.pollingIntervalMs, Keys.captureImages, Keys.maxImageSizeMB, Keys.captureFiles, Keys.maxFileSizeMB,
                    Keys.captureSoundEnabled, Keys.captureSoundName, Keys.captureSoundID, Keys.captureSoundVolume,
                    Keys.ignoredBundleIDs, Capture.captureOnLaunch, Capture.typeBlocklist, Capture.ocrLanguages]
        case .history:
            // The storage ceiling stepper and the retention rules editor are shown in the History pane.
            return [Keys.maxHistoryItems, Keys.allowMultipleCategories, StorageCeiling.defaultsKey,
                    RetentionPreferences.rulesKey]
        case .data:
            return [Keys.iCloudSyncEnabled]
        case .ai:
            return [Keys.aiEnabled, AIProviderStore.Keys.instances, AIProviderStore.Keys.activeID,
                    Keys.aiProvider, Keys.aiModel, Keys.aiBaseURL, Keys.aiAzureAPIVersion,
                    Keys.aiAutoSuggestTitles, Keys.aiAgentAllowScripts, Keys.aiAgentAllowCodeExecution, Keys.aiAgentAllowWebSearch]
        case .intelligence:
            return [Keys.suggestionsEnabled, Keys.suggestionsLimit, Keys.suggestionsUseWindowText, Keys.suggestionsAutoOpen,
                    SuggestionTuning.useFoundationModelsKey,
                    "clippy.semantic.enabled", "clippy.semantic.autoFile.enabled", "clippy.semantic.autoFile.foundationRefinement"]
        case .security:
            return [Capture.sensitiveAutoClearSeconds, Capture.autoClearDeletesHistory,
                    AppLockPreferences.enabledKey, AppLockPreferences.idleMinutesKey]
        case .integrations:
            return [Keys.onePasswordEnabled, Keys.onePasswordVault, Keys.onePasswordAutoClearClipboard,
                    Keys.onePasswordAutoClearDelaySecs, Keys.mcpEnabled, Keys.mcpPort,
                    AutomationSettings.urlSchemeWritesKey, AutomationSettings.spotlightIndexingKey]
        case .snippets:
            return ["clippy.snippets.expansionEnabled", "clippy.snippets.triggerMode", "clippy.snippets.caseSensitive",
                    "clippy.snippets.excludedBundleIDs", "clippy.snippets.allowEnvPlaceholder"]
        case .editor:
            return [ExternalEditorPreference.defaultsKey] + EditorPreferences.Key.all
        case .about:
            return [Keys.logLevel]
        case .scripts: return []
        }
    }

    /// The per-token color override keys (all empty by default).
    static let colorOverrideKeys: [String] = [
        AppSettings.Keys.customPanelHex, AppSettings.Keys.customScrollBgHex, AppSettings.Keys.customCardSurfaceHex,
        AppSettings.Keys.customCardBorderHex, AppSettings.Keys.customHeaderHex, AppSettings.Keys.customFooterHex,
        AppSettings.Keys.customSidebarHex, AppSettings.Keys.customScrollbarHex, AppSettings.Keys.customTextPrimaryHex,
        AppSettings.Keys.customTextSecondaryHex, AppSettings.Keys.customAccentHex, AppSettings.Keys.customSuccessHex,
        AppSettings.Keys.customDangerHex,
    ]

    /// Keys reset by the pane, including obsolete storage that must never be re-imported.
    var resetKeys: [String] {
        self == .appearance ? keys + [AppSettings.Keys.clipColumns] : keys
    }

    /// Every key exportable through preferences export/import.
    static var allExportableKeys: Set<String> { Set(allCases.flatMap(\.keys)) }

    /// True for the grouped-Form panes, which the shell constrains to the centered settings column.
    var usesFormColumn: Bool {
        self != .scripts
    }

    /// Width of the centered settings column, shared by Form and scroll panes.
    static let columnMaxWidth: CGFloat = 600

    /// True when the pane offers "Reset this pane".
    var isResettable: Bool { !keys.isEmpty }

    /// True when the window keeps the pane's view alive after the first visit, so revisits do not rebuild it.
    /// Scripts is a full editor whose state (open script, dialogs) must reset when it is left.
    var retainsView: Bool { self != .scripts }
}

/// Which panes have been visited, so the window mounts each one lazily on first visit and then keeps it.
struct SettingsVisitedPanes: Equatable {
    private(set) var visited: Set<SettingsPaneID> = []

    init() {}

    /// Records a visit. Returns true when the pane was newly retained (false for repeats and unretained panes).
    @discardableResult
    mutating func visit(_ pane: SettingsPaneID) -> Bool {
        guard pane.retainsView else { return false }
        return visited.insert(pane).inserted
    }

    /// Panes to keep mounted, in a stable sidebar-independent order: every visited pane plus the selected one.
    func mounted(selected: SettingsPaneID) -> [SettingsPaneID] {
        SettingsPaneID.allCases.filter { $0 == selected || visited.contains($0) }
    }

    /// The kept-alive deck: `mounted(selected:)` minus panes that are not retained (those render in their own layer).
    func deck(selected: SettingsPaneID) -> [SettingsPaneID] {
        mounted(selected: selected).filter(\.retainsView)
    }
}

/// A labeled group of panes in the sidebar.
struct SettingsPaneSection: Identifiable {
    let title: String
    let panes: [SettingsPaneID]
    var id: String { title }

    /// Every pane appears in exactly one section, in sidebar order.
    static let all: [SettingsPaneSection] = [
        .init(title: "Clippy", panes: [.general, .appearance, .paste]),
        .init(title: "Clipboard", panes: [.capture, .history, .data, .snippets, .editor]),
        .init(title: "Intelligence", panes: [.ai, .intelligence]),
        .init(title: "Privacy & Extensions", panes: [.security, .integrations, .scripts, .about]),
    ]
}

/// Builds the view for a pane.
enum SettingsPaneRegistry {
    /// The pane content. Panes owned by other areas are instantiated by name.
    @MainActor @ViewBuilder
    static func view(for pane: SettingsPaneID) -> some View {
        switch pane {
        case .general: GeneralSettingsTab()
        case .appearance: AppearanceSettingsTab()
        case .paste: PasteSettingsPane()
        case .capture: CaptureSettingsTab()
        case .history: HistorySettingsPane()
        case .data: DataSettingsPane()
        case .snippets: SnippetsSettingsPane()
        case .editor: EditorSettingsPane()
        case .ai: AISettingsTab()
        case .intelligence: IntelligenceSettingsPane()
        case .security: SecuritySettingsPane()
        case .integrations: IntegrationsSettingsTab()
        case .scripts: ScriptsView()
        case .about: AboutSettingsPane()
        }
    }
}

/// True for the pane that is currently shown. Kept-alive panes that are not shown read false.
private struct SettingsPaneActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the pane containing this view is the visible one. Hidden, kept-alive panes read false.
    var settingsPaneActive: Bool {
        get { self[SettingsPaneActiveKey.self] }
        set { self[SettingsPaneActiveKey.self] = newValue }
    }
}

private struct SettingsPaneActivation: ViewModifier {
    @Environment(\.settingsPaneActive) private var active
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { if active { action() } }
            .onChange(of: active) { _, now in if now { action() } }
    }
}

private struct SettingsPaneActivationTask: ViewModifier {
    @Environment(\.settingsPaneActive) private var active
    let action: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.task(id: active) { if active { await action() } }
    }
}

extension View {
    /// Runs `action` when the view appears in the visible pane, and again each time its kept-alive pane is shown.
    /// Replaces `.onAppear` for loads that must refresh on every visit.
    func onSettingsPaneActivated(_ action: @escaping () -> Void) -> some View {
        modifier(SettingsPaneActivation(action: action))
    }

    /// Async variant of `onSettingsPaneActivated`, cancelled when the pane is hidden.
    func settingsPaneTask(_ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(SettingsPaneActivationTask(action: action))
    }
}

/// Stacks every subview at the container's origin at the container's full size. Unlike ZStack it never measures
/// its subviews, so adding or removing a kept-alive pane does not re-measure the others.
private struct SettingsPaneDeck: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// The detail area: every visited pane stays mounted, only the selected one is visible and interactive.
/// Panes mount lazily on first visit, so opening the window does not pay for panes never opened.
struct SettingsPaneStack: View {
    let model: SettingsShellModel
    let reduceMotion: Bool
    /// Runs after a pane switch lays out (returns focus to the search field).
    let settle: @MainActor () async -> Void
    @State private var visited = SettingsVisitedPanes()

    init(model: SettingsShellModel, reduceMotion: Bool, settle: @escaping @MainActor () async -> Void) {
        self.model = model
        self.reduceMotion = reduceMotion
        self.settle = settle
    }

    var body: some View {
        let selected = model.selection
        // The panes sit in an overlay of a flexible clear base, so no pane's intrinsic size (hidden ones included)
        // can change the detail area or the window: it is always exactly what the window gives it.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                SettingsPaneDeck {
                    ForEach(visited.deck(selected: selected)) { pane in
                        SettingsPaneSlot(pane: pane, model: model, isActive: pane == selected, reduceMotion: reduceMotion)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .zIndex(pane == selected ? 1 : 0)
                    }
                }
            }
            // A pane that is not retained (Scripts) lives only while selected, above the deck, so entering or
            // leaving it never changes the deck's child set.
            .overlay {
                if !selected.retainsView {
                    SettingsPaneSlot(pane: selected, model: model, isActive: true, reduceMotion: reduceMotion)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipped()
        .onChange(of: selected, initial: true) { _, pane in _ = visited.visit(pane) }
        .task(id: selected) { await settle() }
        // The pane title lives in the window toolbar, the same for every pane.
        .navigationTitle(selected.title)
    }
}

/// One mounted pane. Hidden panes are invisible, ignore hits, are skipped by VoiceOver and are disabled,
/// so they never take keyboard focus or fire shortcuts.
private struct SettingsPaneSlot: View {
    let pane: SettingsPaneID
    let model: SettingsShellModel
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPaneRegistry.view(for: pane)
                .onChange(of: model.jumpToken) { _, _ in scrollToPendingJump(proxy) }
                // A kept-alive pane that becomes active while a jump is pending (token already changed) still scrolls.
                .onChange(of: isActive) { _, now in if now { scrollToPendingJump(proxy) } }
        }
        .environment(\.settingsShell, model)
        .environment(\.settingsFlashRow, isActive ? model.flashRow : nil)
        .environment(\.settingsPaneActive, isActive)
        .disabled(!isActive)
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }

    private func scrollToPendingJump(_ proxy: ScrollViewProxy) {
        guard isActive, let target = model.flashRow else { return }
        withAnimation(ClippyMotion.animation(.standard, reduce: reduceMotion)) { proxy.scrollTo(target, anchor: .center) }
    }
}
