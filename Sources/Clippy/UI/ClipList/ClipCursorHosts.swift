import SwiftUI

// Small host views that read `ClipCursorModel` in their own `body`. `ClipListView.body` and the list
// builder never read the cursor, so a cursor move re-evaluates only these hosts and the two rows whose
// flags flipped.

#if DEBUG
/// Render counters for `ClipListCursorRenderTests`: how often the panel body, a row body and the preview
/// host body ran. Compiled out of release builds.
@MainActor
enum ClipListRenderProbe {
    static var parentBodyCount = 0
    static var previewBodyCount = 0
    /// Row body runs per clip id (card and row views).
    static var rowBodyCounts: [Int64: Int] = [:]
    /// List builder (`sectionedListBody`) runs.
    static var listBuilderCount = 0
    /// `ContextMenuGate` body runs per clip id.
    static var gateBodyCounts: [Int64: Int] = [:]
    /// `RowDecorations` body runs per clip id.
    static var decorationBodyCounts: [Int64: Int] = [:]

    /// `ClipListView.searchBar` evaluations (the warning notice and chip row container).
    static var searchBarCount = 0
    /// `ClipListView.searchField` evaluations (the text field row).
    static var searchFieldCount = 0
    /// `SearchChipsRow` body runs (the filter row).
    static var filterRowCount = 0
    /// Footer content (`footerContent`) runs.
    static var footerCount = 0
    /// `CategorySidePane` body runs.
    static var sidebarBodyCount = 0
    /// `SidebarCounts.snapshot` rebuilds (a `ClipStore.sidebarCountsSnapshot` cache miss).
    static var sidebarCountsBuildCount = 0
    /// `ClipStore.clipsForCategory` runs that did the filter (cache miss with a query).
    static var categoryFilterRunCount = 0
    /// `ClipListView.computeClips` runs (a `visibleClips` memo miss, or an uncached pane).
    static var visibleClipsRecomputeCount = 0
    /// `ClipListView.clips(for:)` calls, hit or miss.
    static var visibleClipsCallCount = 0

    /// `ListBuildGate.==` calls, how many found differing keys, and `ListBuildGate.init` calls.
    static var gateEqualsCalls = 0
    static var gateEqualsFalse = 0
    static var gateInits = 0

    static func reset() {
        parentBodyCount = 0
        previewBodyCount = 0
        rowBodyCounts = [:]
        listBuilderCount = 0
        gateBodyCounts = [:]
        decorationBodyCounts = [:]
        searchBarCount = 0
        searchFieldCount = 0
        filterRowCount = 0
        footerCount = 0
        sidebarBodyCount = 0
        sidebarCountsBuildCount = 0
        categoryFilterRunCount = 0
        visibleClipsRecomputeCount = 0
        visibleClipsCallCount = 0
        gateEqualsCalls = 0
        gateEqualsFalse = 0
        gateInits = 0
        inspectorBarCount = 0
        ClipQueryParseCounter.reset()
    }

    static func noteSearchBar() { searchBarCount += 1 }
    static func noteSearchField() { searchFieldCount += 1 }
    static func noteFilterRow() { filterRowCount += 1 }
    static func noteFooter() { footerCount += 1 }
    static func noteSidebar() { sidebarBodyCount += 1 }
    static func noteSidebarCountsBuild() { sidebarCountsBuildCount += 1 }
    static func noteCategoryFilterRun() { categoryFilterRunCount += 1 }
    static func noteVisibleClipsRecompute() { visibleClipsRecomputeCount += 1 }
    static func noteVisibleClipsCall() { visibleClipsCallCount += 1 }
    /// `ClipQueryParser.parse` calls from any thread (the search runs off the main actor).
    static var parseCount: Int { ClipQueryParseCounter.count }

    /// `InspectorActionBar` body runs.
    static var inspectorBarCount = 0
    static func noteInspectorBar() { inspectorBarCount += 1 }

    static func noteParent() { parentBodyCount += 1 }
    static func notePreview() { previewBodyCount += 1 }
    static func noteRow(_ id: Int64?) { rowBodyCounts[id ?? -1, default: 0] += 1 }
    static func noteList() { listBuilderCount += 1 }
    static func noteGate(_ id: Int64?) { gateBodyCounts[id ?? -1, default: 0] += 1 }
    static func noteDecorations(_ id: Int64?) { decorationBodyCounts[id ?? -1, default: 0] += 1 }
}

/// Thread-safe counter for `ClipQueryParser.parse`, which the database search calls off the main actor.
enum ClipQueryParseCounter {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var value = 0

    static var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    static func note() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        value = 0
        lock.unlock()
    }
}
#endif

/// Scrolls the list to the cursor row when the cursor clip changes. Attached as a background of the
/// `ScrollView`, so the list builder itself does not observe the cursor.
struct CursorScrollObserver: View {
    let cursor: ClipCursorModel
    let proxy: ScrollViewProxy

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: cursor.cursorID) { _, newID in
                // Same identity type as the rows' `.id(clip.id)` (an optional id).
                guard newID != nil else { return }
                proxy.scrollTo(newID, anchor: nil)
            }
    }
}

/// Preview column that follows the cursor clip (at the pace of `ClipCursorModel.inspect`). Its buttons act on the
/// clip under the cursor.
struct ClipPreviewHost: View {
    let cursor: ClipCursorModel
    let store: ClipStore
    let onPaste: (Clip) -> Void

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.notePreview()
        #endif
        // completedQuery (the query whose results are shown), not the live query: a keystroke must not rebuild the column.
        ClipPreviewColumn(
            clip: cursor.inspectedClip, query: store.highlightQuery,
            onQuickLook: { if let clip = cursor.cursorClip { QuickLookController.shared.toggle(for: clip) } },
            onPaste: { if let clip = cursor.cursorClip { onPaste(clip) } },
            onCopy: { store.copyOwnText($0) })
    }
}

/// Auto-file tray, shown while the cursor clip is the one the suggestion was made for.
struct AutoFileTrayHost: View {
    let cursor: ClipCursorModel
    let onAccept: (AutoFileSuggestion) -> Void
    let onDismiss: (AutoFileSuggestion) -> Void

    var body: some View {
        if let id = cursor.cursorID, id == cursor.autoFileClipID, !cursor.autoFileItems.isEmpty {
            AutoFileTray(items: cursor.autoFileItems, onAccept: onAccept, onDismiss: onDismiss)
        }
    }
}

/// Side effects of a cursor move, kept out of the panel body: the keyboard-reveal remask and the passive
/// auto-file suggestion for the cursor clip.
struct CursorSideEffects: View {
    let cursor: ClipCursorModel
    let store: ClipStore
    @Binding var revealedClipID: Int64?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // Write only on change: a @State write re-evaluates the panel body.
            .onChange(of: cursor.cursorID) { _, _ in if revealedClipID != nil { revealedClipID = nil } }
            .task(id: cursor.cursorID) { await refreshAutoFile() }
    }

    /// Passive suggestion for the cursor uncategorized text clip; runs only with the auto-file opt-in.
    private func refreshAutoFile() async {
        // Runs on every cursor move: the suggestion state lives on the cursor model (not the panel's @State),
        // so none of these writes re-evaluates `ClipListView.body`; each writes only on change.
        cursor.setAutoFile(clipID: nil, items: [])
        guard SemanticSearchPreferences.standard.isAutoFileEnabled, let clip = cursor.cursorClip, clip.contentKind == .text,
              store.categoryIDs(for: clip).isEmpty, let mapped = ClipDatabaseAutoFileSource.autoFileClip(clip) else { return }
        guard let found = await AutoFileService.shared.suggestion(for: mapped, database: store.database, force: false),
              !Task.isCancelled else { return }
        cursor.setAutoFile(clipID: clip.id, items: trayItems(for: found), contentKey: mapped.contentKey)
    }

    private func trayItems(for suggestion: AutoFileSuggestion) -> [AutoFileTrayItem] {
        let name = store.categories.first { $0.id == suggestion.categoryID }?.name ?? "Category"
        return [AutoFileTrayItem(suggestion: suggestion, categoryName: name)]
    }
}

/// Builds its content from the size of the multi-selection (batch bar, footer) so only this host re-runs
/// when the count changes.
struct CursorCountHost<Content: View>: View {
    let cursor: ClipCursorModel
    private let content: (Int) -> Content

    init(cursor: ClipCursorModel, @ViewBuilder content: @escaping (Int) -> Content) {
        self.cursor = cursor
        self.content = content
    }

    var body: some View {
        content(cursor.multiCount)
    }
}

/// Command palette whose commands are built here, only while it is open, and rebuilt when the cursor or
/// the selection size changes (they bind to the current selection).
struct PaletteSlot: View {
    let cursor: ClipCursorModel
    let commands: () -> [any PaletteCommand]
    let onDismiss: () -> Void
    @State private var registration: UUID?

    var body: some View {
        let _ = cursor.cursorID
        let _ = cursor.multiCount
        CommandPaletteHost(commands: commands(), onDismiss: onDismiss)
            .onAppear { registration = PanelPaletteState.shared.register(onDismiss) }
            .onDisappear {
                if let registration { PanelPaletteState.shared.unregister(registration) }
                registration = nil
            }
    }
}

/// Context menu content for one row, built only for a row that can open it now: the hovered row, the cursor
/// row, or a multi-selected row. Other rows skip the per-press cost. The target is resolved when the menu
/// opens (this body runs then), from the model's current state, so a right-click on an unselected row (the
/// event monitor moves the cursor to it first) or inside a multi-selection builds the right menu.
/// It reads only the row's own flags, so a selection change re-runs just the gates whose flags flipped.
struct ContextMenuGate<Content: View>: View {
    let id: Int64?
    let rowState: RowSelectionFlags
    private let content: () -> Content

    init(id: Int64?, rowState: RowSelectionFlags, @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.rowState = rowState
        self.content = content
    }

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.noteGate(id)
        #endif
        if id != nil, rowState.isHovered || rowState.isCursor || rowState.isSelected {
            content()
        }
    }
}

/// Digit badge (1-9) shown on the first nine rows while Cmd+Option is held, plus the cursor ring on a
/// multi-selection (KEY-04). A non-cursor row reads neither `multiCount` nor, past the ninth, the badge flag.
struct RowDecorations: View {
    let rowState: RowSelectionFlags
    let cursor: ClipCursorModel
    let index: Int
    /// Clip id, for the render probe only.
    let clipID: Int64?
    @Environment(\.clippyTokens) private var tokens
    /// Match the cell's own shape: cards use the card radius, rows the control radius.
    let cornerRadius: CGFloat

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.noteDecorations(clipID)
        #endif
        ZStack(alignment: .topTrailing) {
            if rowState.isCursor, cursor.multiCount >= 2 {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tokens.accent, lineWidth: 2)
            }
            if index < 9, cursor.quickPasteVisible {
                KeyCap("\u{2325}\u{2318}\(index + 1)")
                    .padding(6)
            }
        }
        .allowsHitTesting(false)
    }
}
