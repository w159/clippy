import SwiftUI
import AppKit

/// Transient state for the feature integrations (sheets, preview column width, auto-file tray, smart filter).
struct ClipListFeatureState {
    var transformClip: Clip?
    var translateClip: Clip?
    var describeClip: Clip?
    var panelWidth: CGFloat = 0
    /// Clips of the selected smart collection; nil when no smart collection filters History.
    var smartClips: [Clip]?
    var autoFileClipID: Int64?
    var autoFileItems: [AutoFileTrayItem] = []
    var autoFileContentKey = ""

    /// True when a tray suggestion (or its clip id) is held. Reset writes check this first: a write to the
    /// `features` @State struct re-evaluates the whole panel body even when the value did not change.
    var hasAutoFileState: Bool { autoFileClipID != nil || !autoFileItems.isEmpty }
}

/// Sheets, geometry and background refresh hooks for the features. Stateless apart from the bindings it receives.
struct ClipListFeatureModifier: ViewModifier {
    var store: ClipStore
    var smartCollections: SmartCollectionSelection
    @Binding var features: ClipListFeatureState
    let selectedClip: Clip?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { features.panelWidth = $0 }
            .sheet(item: $features.transformClip) { clip in
                TransformPickerView(clip: clip, sink: ClipStoreTransformSink(store: store, clip: clip),
                                    onClose: { features.transformClip = nil })
            }
            .sheet(item: $features.translateClip) { clip in
                TranslateClipSheet(clipID: clip.id ?? -1, text: clip.contentText,
                                   isSensitive: SensitiveContent.isSensitive(clip: clip), sink: ClipStoreTranslateSink(store: store))
            }
            .sheet(item: $features.describeClip) { clip in
                if let url = store.imageURL(for: clip) {
                    DescribeImageSheet(imageURL: url, isSensitive: SensitiveContent.isSensitive(clip: clip),
                                       onSaveAsClip: { store.saveDerivedText($0, source: "Clippy Vision") })
                }
            }
            .onChange(of: smartCollections.selectedID) { _, _ in refreshSmartClips() }
            .onChange(of: store.clips) { _, _ in refreshSmartClips() }
            .task(id: selectedClip?.id) { await refreshAutoFile() }
    }

    private func refreshSmartClips() {
        // No active rule: write nil only when something is held, not on every clips pulse.
        guard smartCollections.activeRule != nil else {
            if features.smartClips != nil { features.smartClips = nil }
            return
        }
        features.smartClips = smartCollections.selectedClips()
    }

    /// Passive suggestion for the selected uncategorized text clip; runs only with the auto-file opt-in.
    private func refreshAutoFile() async {
        // Runs on every cursor move: clear the tray only when it holds something (with the feature off it never does).
        if features.hasAutoFileState {
            features.autoFileItems = []
            features.autoFileClipID = nil
        }
        guard SemanticSearchPreferences.standard.isAutoFileEnabled, let clip = selectedClip, clip.contentKind == .text,
              store.categoryIDs(for: clip).isEmpty, let mapped = ClipDatabaseAutoFileSource.autoFileClip(clip) else { return }
        guard let found = await AutoFileService.shared.suggestion(for: mapped, database: store.database, force: false),
              !Task.isCancelled else { return }
        features.autoFileContentKey = mapped.contentKey
        features.autoFileItems = trayItems(for: found)
        features.autoFileClipID = clip.id
    }

    private func trayItems(for suggestion: AutoFileSuggestion) -> [AutoFileTrayItem] {
        let name = store.categories.first { $0.id == suggestion.categoryID }?.name ?? "Category"
        return [AutoFileTrayItem(suggestion: suggestion, categoryName: name)]
    }
}

extension ClipListView {
    // MARK: - Layout

    /// Main pane, auto-file tray and optional preview column (wide panel only).
    var mainWithFeatures: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                mainPane
                autoFileTray
            }
            .layoutProbe("list.column")
            if showsPreviewColumn {
                // completedQuery (the query whose results are shown), not the live query: a keystroke must not rebuild the column.
                ClipPreviewColumn(
                    clip: selectedClip, query: store.completedQuery,
                    onQuickLook: { if let clip = selectedClip { QuickLookController.shared.toggle(for: clip) } },
                    onPaste: { if let clip = selectedClip { onPaste(clip, settings.pastePlainTextByDefault) } })
            }
        }
    }

    /// True when the preview column is on, the panel is wide enough and the pane lists at least one clip.
    var showsPreviewColumn: Bool {
        guard PreviewColumnPreferences.isVisible(panelWidth: features.panelWidth, enabled: previewColumnEnabled) else { return false }
        switch selection {
        case .suggestions: return true
        // An empty list (no clips, no search results) gives its empty state the whole width.
        case .history, .category: return !visibleClips.isEmpty
        default: return false
        }
    }

    @ViewBuilder
    var autoFileTray: some View {
        if let clip = selectedClip, clip.id == features.autoFileClipID, !features.autoFileItems.isEmpty {
            AutoFileTray(items: features.autoFileItems, onAccept: acceptAutoFile, onDismiss: dismissAutoFile)
        }
    }

    private func acceptAutoFile(_ suggestion: AutoFileSuggestion) {
        store.fileClip(id: suggestion.clipID, intoCategory: suggestion.categoryID)
        features.autoFileItems = []
    }

    private func dismissAutoFile(_ suggestion: AutoFileSuggestion) {
        AutoFileService.shared.dismiss(suggestion, contentKey: features.autoFileContentKey)
        features.autoFileItems = []
    }

    /// Explicit "Suggest Category": works without the passive opt-in, but never for sensitive or non-text clips.
    func requestAutoFile(_ clip: Clip) {
        guard ClipFeatureMenuPolicy.items(for: clip).contains(.suggestCategory),
              let mapped = ClipDatabaseAutoFileSource.autoFileClip(clip) else { return }
        Task { @MainActor in
            let found = await AutoFileService.shared.suggestion(for: mapped, database: store.database, force: true)
            guard let found else { showStatusBanner("No category suggestion for this clip."); return }
            let name = store.categories.first { $0.id == found.categoryID }?.name ?? "Category"
            features.autoFileContentKey = mapped.contentKey
            features.autoFileItems = [AutoFileTrayItem(suggestion: found, categoryName: name)]
            features.autoFileClipID = clip.id
        }
    }

    // MARK: - History smart filter

    /// Applies the selected smart collection to the History list.
    func smartFiltered(_ base: [Clip]) -> [Clip] {
        guard let smart = features.smartClips else { return base }
        if !HistoryPanePolicy.isSearching(store.query) { return smart.filter { !store.isPinned($0) } }
        // Search hits are checked against the rule itself, not against the newest
        // `selectedClips` members: a match older than that cap must still show.
        let members = smartCollections.members(among: base.compactMap(\.id))
        return base.filter { $0.id.map(members.contains) ?? false }
    }

    // MARK: - Keyboard

    /// Space toggles Quick Look for the selected clip while the list (not a text field) has focus.
    func handleQuickLookKey(_ press: KeyPress, source: PanelFocusTarget) -> KeyPress.Result? {
        guard press.key == .space, press.modifiers.isEmpty, source == .list, let clip = selectedClip else { return nil }
        QuickLookController.shared.toggle(for: clip)
        return .handled
    }

    // MARK: - Actions

    func saveAsSnippet(_ clip: Clip) {
        guard ClipFeatureMenuPolicy.items(for: clip).contains(.saveSnippet) else { return }
        do {
            try SnippetStore.shared.add(Snippet(title: clip.userTitle ?? String(clip.previewText.prefix(40)), body: clip.contentText))
            showStatusBanner("Saved as snippet. Add an abbreviation in Snippets.", severity: .success)
        } catch {
            showStatusBanner("Could not save the snippet.", severity: .failure)
        }
    }

    func quickTransform(_ clip: Clip, id: String) {
        guard ClipFeatureMenuPolicy.items(for: clip).contains(.transform), let item = TransformRegistry.transform(id: id) else { return }
        do {
            store.saveDerivedText(try item.transform(clip.contentText), source: "Clippy Transform")
            showStatusBanner("Saved \(item.title) result as a new clip.", severity: .success)
        } catch {
            showStatusBanner("That transform could not be applied.", severity: .failure)
        }
    }

    func presentTransform(_ clip: Clip) {
        if ClipFeatureMenuPolicy.items(for: clip).contains(.transform) { features.transformClip = clip }
    }

    // MARK: - Palette

    /// Palette commands contributed by the features. Sensitive selections disable everything except Quick Look's own guard.
    var featurePaletteCommands: [any PaletteCommand] {
        let clip = selectedClip
        let allowed = clip.map { ClipFeatureMenuPolicy.items(for: $0) } ?? []
        let usable = allowed.isEmpty ? nil : clip
        let isText = usable?.contentKind == .text
        var commands: [any PaletteCommand] = PreviewPaletteCommands.commands(selectedClip: usable)
        commands += PasteStackCommands.make(
            selectedClips: { actionableClips.filter { !ClipFeatureMenuPolicy.items(for: $0).isEmpty } },
            database: { store.database })
        commands += SnippetTransformIntegration.paletteCommands(
            clip: usable, transform: presentTransform, newSnippet: saveAsSnippet, searchSnippets: { selection = .snippets })
        commands += SemanticIntegration.paletteCommands(
            hasSelection: isText, hasImageSelection: usable?.contentKind == .image,
            translate: { if let usable, isText { features.translateClip = usable } },
            describe: { if let usable, usable.contentKind == .image { features.describeClip = usable } },
            suggestCategory: { if let usable { requestAutoFile(usable) } })
        return commands
    }

    // MARK: - Context menu

    /// Extra batch items: merge and add-to-stack over the non-sensitive part of the selection.
    @ViewBuilder
    func batchFeatureMenuItems() -> some View {
        let eligible = ClipMergeActions.eligible(actionableClips)
        Divider()
        Button("Merge \(eligible.count) Clips") { ClipMergeActions.mergeSelected(eligible, database: store.database) }
            .disabled(eligible.count < 2)
        Button("Add \(eligible.count) to Paste Stack") { eligible.forEach { PasteStackController.shared.add($0) } }
            .disabled(eligible.isEmpty)
    }
}
