import SwiftUI
import AppKit

// Row assembly for `ClipListView`: the end-of-list drop zone and the
// `card(for:at:metadata:)` builder with its gestures and callbacks.

/// Settings every row needs, read once per list build and passed down as values: each `AppSettings` read
/// goes to UserDefaults, which was paid per row per body pass.
struct RowEnvironment {
    let density: ClipDensity
    let suggestionsEnabled: Bool
    let aiEnabled: Bool
    let showAppIcons: Bool
    let rowHeights: RowHeightMetrics

    @MainActor
    init(settings: AppSettings, density: ClipDensity) {
        self.density = density
        suggestionsEnabled = settings.suggestionsEnabled
        aiEnabled = settings.aiEnabled
        showAppIcons = settings.showAppIcons
        rowHeights = RowHeightMetrics(settings: settings)
    }
}

extension ClipListView {
    /// Full-width drop target placed after the last clip in a category pane so a
    /// clip reorder drag can land past the end. `moveClip(before: nil)` appends.
    func trailingClipDropZone(inCategory categoryID: Int64) -> some View {
        Rectangle()
            .fill(.clear)
            .frame(maxWidth: .infinity)
            .frame(height: 10)
            .contentShape(Rectangle())
            .reorderTrailingDropDestination(kind: "clip", isTargeted: $draggingOverTrailingClip) { draggedID in
                store.moveClip(draggedID, inCategory: categoryID, before: nil)
            }
            .accessibilityHidden(true)
    }

    /// Builds one history row. Modifier order is load-bearing: the high-priority
    /// double-tap and the simultaneous single-tap sit after the reorder modifier
    /// that owns the only `.draggable`.
    func card(for clip: Clip, at index: Int, metadata: [Int64: CardMetadata], env: RowEnvironment) -> some View {
        let clipID = clip.id ?? -1
        let categoryID = activeCategoryID
        // The row's own selection flags: only the rows whose flag flips re-render on a cursor move.
        let rowState = cursor.rowState(for: clipID)
        return cardBody(for: clip, at: index, metadata: metadata, env: env, rowState: rowState)
        // Drag payload is managed entirely by CategoryReorderModifier so that
        // only one .draggable is ever applied to this view. Two stacked
        // .draggable modifiers on the same view cause SwiftUI to use only the
        // inner one, silently dropping the outer reorder token.
        .modifier(CategoryReorderModifier(
            clipID: clipID,
            categoryID: categoryID,
            store: store,
            item: dragItem(for: clip, categoryID: categoryID)
        ))
        // Tap gestures are attached via .simultaneousGesture so they process at
        // the SAME priority as, and concurrently with, the .draggable's own drag
        // gesture instead of competing for recognition. A plain .onTapGesture is
        // a normal-precedence gesture that competes with the view's gestures, and
        // on macOS its mouse-down often claims the press before the drag can
        // begin, so the drag never starts. .simultaneousGesture lets the tap and
        // the drag both be recognized: a click-without-move fires the tap, a
        // press-and-move starts the drag.
        //   Apple docs, "Composing SwiftUI gestures" + simultaneousGesture(_:):
        //   "they all execute when triggered, rather than competing for
        //   recognition ... without one preventing the other from executing."
        //   (developer.apple.com/documentation/swiftui/composing-swiftui-gestures)
        // highPriorityGesture is used ONLY for the double-tap so SwiftUI waits
        // for the double-click timeout before the count:1 tap commits, which
        // stops the single-tap from firing on both clicks of a double-click
        // (audit: single-tap fires on both clicks of a double-click paste). It
        // is NOT applied to the count:1 tap: that stays .simultaneousGesture so
        // the drag (which needs the press-and-move path) still coexists with
        // single-click selection. The earlier "highPriorityGesture hard-blocks
        // the drag" note applied to putting high priority on the tap that
        // competes with the drag; the double-tap does not compete with it.
        //   Double-click -> paste/activate (configurable primary action)
        //   Cmd-click     -> toggle this clip in the multi-selection
        //   Shift-click   -> extend the multi-selection range from the anchor
        //   Plain click   -> handleRowClick with no modifiers (select)
        .overlay {
            RowDecorations(rowState: rowState, cursor: cursor, index: index, clipID: clip.id,
                           // Match the cell's own shape: cards use the card radius, rows the control radius.
                           cornerRadius: env.density == .cards ? ClippyRadius.card : ClippyRadius.control)
        }
        .onHover { inside in cursor.hoverChanged(id: clip.id, inside: inside) }
        .highPriorityGesture(TapGesture(count: 2).onEnded { onPrimary(clip) })
        .simultaneousGesture(TapGesture(count: 1).onEnded { handleCardTap(clip, at: index) })
        // Menu content is built only for a row that can open it now: the hovered
        // row (hover precedes any right-click, see the monitor in +Keyboard), the
        // cursor row, or a multi-selected row. Other rows skip the per-press cost.
        // The gate reads the row's flags, so the parent body does not. The menu's targets are resolved when
        // it opens, from the model's non-observed selection.
        .contextMenu {
            let selection = cursor.published
            ContextMenuGate(id: clip.id, rowState: rowState) { cardContextMenu(for: clip, selection: selection) }
        }
        .popover(
            isPresented: Binding(
                get: { categoryCreationClip?.id == clip.id },
                set: { if !$0 { categoryCreationClip = nil } }
            )
        ) {
            categoryCreationPopover(for: clip)
        }
    }

    /// The card or row (per density) with every callback wired to the list actions.
    func cardBody(for clip: Clip, at index: Int, metadata: [Int64: CardMetadata], env: RowEnvironment,
                  rowState: RowSelectionFlags) -> some View {
        // The highlight (the multi-selection, else the cursor row) is read by the row itself from `rowState`;
        // the model carries no selection, so a cursor move does not change any row's inputs.
        // PERF: rows highlight the query whose results are on screen (not the live text field), so a keystroke
        // re-renders no row until results land; the parse is memoized by query string.
        let highlightQuery = store.highlightQuery
        let parsedQuery: ParsedQuery? = highlightQuery.isEmpty ? nil : SearchHighlight.parsed(highlightQuery)
        let meta = clip.id.flatMap { metadata[$0] }
        let model = ClipCardModel.make(
            clip: clip,
            isSelected: false,
            isPinned: meta?.isPinned ?? store.isPinned(clip),
            isSensitive: CardSensitivity.isSensitive(clip),
            // PERF: per-clip OCR state (OCR-05), so an OCR start/finish no longer invalidates every row; only image-like clips run OCR.
            isOCRRunning: clip.isImageLike && (clip.id.map { store.ocrProgress(for: $0).isRunning } ?? false),
            query: highlightQuery,
            parsedQuery: parsedQuery,
            isKeyRevealed: clip.id != nil && clip.id == revealedClipID
        )
        // PERF: a value plus a closure, not a `Binding`: a fresh Binding per build re-ran every row body.
        let renaming = renamingClipID == clip.id
        let setRenaming: (Bool) -> Void = { active in
            if active { beginRename(of: clip.id) } else { renamingClipID = nil }
        }
        let density = env.density
        let extract: (() -> Void)? = clip.isImageLike ? { runOCR(on: clip) } : nil
        let similar: (() -> Void)? = env.suggestionsEnabled && clip.contentKind == .text
            ? { showSimilarClips(to: clip) }
            : nil
        return Group {
            if density == .cards {
                ClipCardView(
                    clip: clip,
                    model: model,
                    rowState: rowState,
                    categoryColors: meta?.categoryColors ?? [],
                    pinnedCategory: meta?.pinnedCategory,
                    query: highlightQuery,
                    isRenaming: renaming,
                    setRenaming: setRenaming,
                    onActivate: { handleRowClick(clip, at: index, modifiers: []) },
                    onPaste: { onPaste(clip, settings.pastePlainTextByDefault) },
                    onPastePlain: { onPaste(clip, true) },
                    onSendKeystrokes: { requestSendKeystrokes(clip) },
                    onEdit: { onEdit(clip) },
                    onTogglePin: { store.togglePin(clip) },
                    onDelete: { requestDelete(clip) },
                    onRename: { store.renameClip(clip, userTitle: $0) },
                    onExtractText: extract,
                    onFindSimilar: similar,
                    onPasteFile: { onPasteFile(clip, false) },
                    onMoveFile: { onPasteFile(clip, true) },
                    aiMenuContent: env.aiEnabled && clip.contentKind == .text && !model.isSensitive
                        ? { AnyView(aiMenuItems(for: clip)) }
                        : nil
                )
            } else {
                ClipRowView(
                    clip: clip,
                    model: model,
                    rowState: rowState,
                    density: density,
                    query: highlightQuery,
                    parsedQuery: parsedQuery,
                    showAppIcons: env.showAppIcons,
                    heights: env.rowHeights,
                    actions: ClipRowActions(
                        paste: { onPaste(clip, settings.pastePlainTextByDefault) },
                        pastePlain: { onPaste(clip, true) },
                        togglePin: { store.togglePin(clip) },
                        delete: { requestDelete(clip) },
                        beginRename: { beginRename(of: clip.id) },
                        edit: ClipEditPolicy.canEdit(kind: clip.contentKind, isSensitive: model.isSensitive) ? { onEdit(clip) } : nil,
                        openImage: clip.isImageLike && !model.isSensitive ? { QuickLookController.shared.toggle(for: clip) } : nil,
                        extractText: extract,
                        findSimilar: similar
                    ),
                    pinnedCategory: meta?.pinnedCategory,
                    isRenaming: renaming,
                    setRenaming: setRenaming,
                    onRename: { store.renameClip(clip, userTitle: $0) }
                )
                .equatable()
            }
        }
        .id(clip.id)
    }

    /// Single-tap handler. NSEvent.modifierFlags reads the live keyboard state at
    /// click time; TapGesture carries no modifier info of its own.
    func handleCardTap(_ clip: Clip, at index: Int) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            handleRowClick(clip, at: index, modifiers: .command)
        } else if mods.contains(.shift) {
            handleRowClick(clip, at: index, modifiers: .shift)
        } else {
            handleRowClick(clip, at: index, modifiers: [])
        }
    }

    /// Body of the "new category" popover: creates the category and files the clip.
    @ViewBuilder
    func categoryCreationPopover(for clip: Clip) -> some View {
        CategoryEditorView(category: nil, knownBundleIDs: store.knownBundleIDs, existingNames: store.existingCategoryNames()) { name, colorHex, iconKind, iconValue in
            // Create the category and file the clip into it in one step.
            // Filing goes through fileClip (inside), so single-category mode is respected.
            store.createCategory(named: name, colorHex: colorHex, iconKind: iconKind, iconValue: iconValue, filing: clip.id)
        }
    }
}
