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
    // The auto-file tray state lives on `ClipCursorModel`: it changes on cursor moves, and a write to this
    // @State struct re-evaluates the whole panel body.
}

/// Sheets, geometry and background refresh hooks for the features. Stateless apart from the bindings it receives.
struct ClipListFeatureModifier: ViewModifier {
    var store: ClipStore
    var smartCollections: SmartCollectionSelection
    @Binding var features: ClipListFeatureState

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
    }

    private func refreshSmartClips() {
        // No active rule: write nil only when something is held, not on every clips pulse.
        guard smartCollections.activeRule != nil else {
            if features.smartClips != nil { features.smartClips = nil }
            return
        }
        features.smartClips = smartCollections.selectedClips()
    }

    // The passive auto-file suggestion for the cursor clip follows the cursor, so it lives in `CursorSideEffects`.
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
                // The host reads the cursor clip, so a cursor move re-runs only the preview, not this body.
                ClipPreviewHost(cursor: cursor, store: store, onPaste: { clip in onPaste(clip, settings.pastePlainTextByDefault) })
            }
        }
    }

    /// True when the preview column is on, the panel is wide enough and the pane lists at least one clip.
    var showsPreviewColumn: Bool {
        guard PreviewColumnPreferences.isVisible(panelWidth: features.panelWidth, enabled: previewColumn.isEnabled) else { return false }
        switch selection {
        case .suggestions: return true
        // An empty list (no clips, no search results) gives its empty state the whole width.
        case .history, .category: return !visibleClips.isEmpty
        default: return false
        }
    }

    var autoFileTray: some View {
        AutoFileTrayHost(cursor: cursor, onAccept: acceptAutoFile, onDismiss: dismissAutoFile)
    }

    private func acceptAutoFile(_ suggestion: AutoFileSuggestion) {
        store.fileClip(id: suggestion.clipID, intoCategory: suggestion.categoryID)
        cursor.clearAutoFileItems()
    }

    private func dismissAutoFile(_ suggestion: AutoFileSuggestion) {
        AutoFileService.shared.dismiss(suggestion, contentKey: cursor.autoFileContentKey)
        cursor.clearAutoFileItems()
    }

    /// Explicit "Suggest Category": works without the passive opt-in, but never for sensitive or non-text clips.
    func requestAutoFile(_ clip: Clip) {
        guard ClipFeatureMenuPolicy.items(for: clip).contains(.suggestCategory),
              let mapped = ClipDatabaseAutoFileSource.autoFileClip(clip) else { return }
        Task { @MainActor in
            let found = await AutoFileService.shared.suggestion(for: mapped, database: store.database, force: true)
            guard let found else { showStatusBanner("No category suggestion for this clip."); return }
            let name = store.categories.first { $0.id == found.categoryID }?.name ?? "Category"
            cursor.setAutoFile(clipID: clip.id, items: [AutoFileTrayItem(suggestion: found, categoryName: name)],
                               contentKey: mapped.contentKey)
        }
    }

    // MARK: - History smart filter

    /// Applies the selected smart collection to the History list.
    func smartFiltered(_ base: [Clip]) -> [Clip] {
        guard let smart = features.smartClips else { return base }
        if !HistoryPanePolicy.isSearching(store.completedQuery) { return smart.filter { !store.isPinned($0) } }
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
        commands += CapturePaletteCommands.make(
            isPaused: CapturePause.shared.isPaused, selectedText: isText ? usable?.contentText : nil,
            pause: { CapturePause.shared.pause($0) }, resume: { CapturePause.shared.resume() },
            forget: { forgetRecent($0) },
            copy: { text in
                store.copyOwnText(text)
                showStatusBanner("Copied the link without tracking.", severity: .success)
            })
        return commands
    }

    /// Asks, then deletes the unfiled clips copied in `window`, and reports the result in the panel.
    func forgetRecent(_ window: ForgetWindow) {
        guard let deleted = ForgetRecentClips.confirmAndForget(window, database: store.database) else {
            showStatusBanner("Could not forget recent clips.", severity: .failure)
            return
        }
        if deleted > 0 {
            showStatusBanner(deleted == 1 ? "Forgot 1 clip." : "Forgot \(deleted) clips.", severity: .success)
        }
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
