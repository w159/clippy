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

    static func reset() {
        parentBodyCount = 0
        previewBodyCount = 0
        rowBodyCounts = [:]
    }

    static func noteParent() { parentBodyCount += 1 }
    static func notePreview() { previewBodyCount += 1 }
    static func noteRow(_ id: Int64?) { rowBodyCounts[id ?? -1, default: 0] += 1 }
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

/// Preview column that follows the cursor clip.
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
            clip: cursor.cursorClip, query: store.completedQuery,
            onQuickLook: { if let clip = cursor.cursorClip { QuickLookController.shared.toggle(for: clip) } },
            onPaste: { if let clip = cursor.cursorClip { onPaste(clip) } })
    }
}

/// Auto-file tray, shown while the cursor clip is the one the suggestion was made for.
struct AutoFileTrayHost: View {
    let cursor: ClipCursorModel
    let autoFileClipID: Int64?
    let items: [AutoFileTrayItem]
    let onAccept: (AutoFileSuggestion) -> Void
    let onDismiss: (AutoFileSuggestion) -> Void

    var body: some View {
        if let id = cursor.cursorID, id == autoFileClipID, !items.isEmpty {
            AutoFileTray(items: items, onAccept: onAccept, onDismiss: onDismiss)
        }
    }
}

/// Side effects of a cursor move, kept out of the panel body: the keyboard-reveal remask and the passive
/// auto-file suggestion for the cursor clip.
struct CursorSideEffects: View {
    let cursor: ClipCursorModel
    let store: ClipStore
    @Binding var features: ClipListFeatureState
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
        // Runs on every cursor move: clear the tray only when it holds something (with the feature off it never does).
        if features.hasAutoFileState {
            features.autoFileItems = []
            features.autoFileClipID = nil
        }
        guard SemanticSearchPreferences.standard.isAutoFileEnabled, let clip = cursor.cursorClip, clip.contentKind == .text,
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

/// Builds its content from the size of the multi-selection (batch bar, footer) so only this host re-runs
/// when the count changes.
struct CursorCountHost<Content: View>: View {
    let cursor: ClipCursorModel
    private let content: (Int) -> Content

    init(cursor: ClipCursorModel, @ViewBuilder content: @escaping (Int) -> Content) {
        self.cursor = cursor
        self.content = content
    }

    var body: some View { content(cursor.multiCount) }
}

/// Command palette whose commands are built here, only while it is open, and rebuilt when the cursor or
/// the selection size changes (they bind to the current selection).
struct PaletteSlot: View {
    let cursor: ClipCursorModel
    let commands: () -> [any PaletteCommand]
    let onDismiss: () -> Void

    var body: some View {
        let _ = cursor.cursorID
        let _ = cursor.multiCount
        CommandPaletteHost(commands: commands(), onDismiss: onDismiss)
    }
}

/// Context menu content for one row, built only for a row that can open it now: the hovered row, the cursor
/// row, or a multi-selected row. Other rows skip the per-press cost.
struct ContextMenuGate<Content: View>: View {
    let rowState: RowSelectionFlags
    let cursor: ClipCursorModel
    private let content: () -> Content

    init(rowState: RowSelectionFlags, cursor: ClipCursorModel, @ViewBuilder content: @escaping () -> Content) {
        self.rowState = rowState
        self.cursor = cursor
        self.content = content
    }

    var body: some View {
        if rowState.isHovered || rowState.isSelected {
            // The batch menu names the selection size.
            let _ = cursor.multiCount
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
    let accent: Color
    /// Match the cell's own shape: cards use the card radius, rows the control radius.
    let cornerRadius: CGFloat

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if rowState.isCursor, cursor.multiCount >= 2 {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(accent, lineWidth: 2)
            }
            if index < 9, cursor.quickPasteVisible {
                KeyCap("\u{2325}\u{2318}\(index + 1)")
                    .padding(6)
            }
        }
        .allowsHitTesting(false)
    }
}
