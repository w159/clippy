import SwiftUI
import AppKit

// Selection model for `ClipListView`: actionable clips, keyboard and range
// selection, row-click handling, paste, and timeline reveal.

extension ClipListView {
    // MARK: - Cursor accessors (handlers only; never read these from `body` or the list builder)

    /// Row index of the cursor in `visibleClips`. Written only through `cursor.commit`.
    var selectedIndex: Int { cursor.cursorIndex }

    /// Explicit multi-selection by clip ID. Empty means "no multi-selection"; in that case the
    /// cursor clip is the single active clip. Written only through `setMultiSelection`.
    var selectedClipIDs: Set<Int64> { cursor.published }

    var rangeModel: RangeSelectionModel {
        get { cursor.rangeModel }
        nonmutating set { cursor.rangeModel = newValue }
    }

    /// The keyboard-anchored clip, tracked across DB pulses so a background capture does not yank the highlight.
    var anchoredClipID: Int64? {
        get { cursor.anchoredClipID }
        nonmutating set { cursor.anchoredClipID = newValue }
    }

    /// True from a query edit until the user moves the cursor: new results select their top match.
    var selectionFollowsTop: Bool {
        get { cursor.selectionFollowsTop }
        nonmutating set { cursor.selectionFollowsTop = newValue }
    }

    /// Column remembered across consecutive Up/Down moves (KEY-03).
    var navColumn: Int? {
        get { cursor.navColumn }
        nonmutating set { cursor.navColumn = newValue }
    }

    /// The card under the pointer, used to resolve right-click selection (KEY-07).
    var hoveredClipID: Int64? { cursor.hoveredClipID }

    /// Replaces the multi-selection, leaving the cursor row where it is.
    func setMultiSelection(_ ids: Set<Int64>) {
        guard ids != cursor.published else { return }
        cursor.updatePublished(ids, clips: visibleClips)
    }

    /// Moves the cursor to `index` with `published` as the multi-selection: the single write path for a move.
    func commitCursor(index: Int, published: Set<Int64>, clips: [Clip]? = nil) {
        cursor.commit(index: index, clips: clips ?? visibleClips, published: published)
    }

    /// The clips batch actions operate on: the explicit multi-selection if any,
    /// otherwise the single keyboard-anchored clip.
    var actionableClips: [Clip] {
        let clips = visibleClips
        let cursorID = clips.indices.contains(selectedIndex) ? clips[selectedIndex].id : nil
        let ids = ActionTargetPolicy.ids(selected: selectedClipIDs, cursorID: cursorID,
                                         order: clips.compactMap(\.id))
        return clips.filter { clip in
            guard let id = clip.id else { return false }
            return ids.contains(id)
        }
    }

    /// The one clip a single-clip action (Return, Cmd+P, Cmd+E, delete) targets:
    /// what is highlighted, which after a Cmd-click deselect is not the cursor row.
    var singleActionClip: Clip? {
        let clips = actionableClips
        return clips.count == 1 ? clips[0] : nil
    }

    // MARK: - Timeline reveal

    /// "Show in Timeline": jump from a search result (or any pane) to the
    /// clip's chronological home. Unpinned clips live in History under their
    /// date bucket; pinned clips never appear in History, so they reveal in
    /// their first category pane instead. Clearing the query refilters the
    /// store synchronously; the pane switch lands on the next view update, so
    /// the actual select-and-scroll is deferred to attemptPendingReveal.
    func revealInTimeline(_ clip: Clip) {
        pendingRevealClipID = clip.id
        // The query clear below must not reset the cursor to row 0 afterwards.
        revealQueryGuard.arm(currentQuery: store.query)
        store.query = ""
        if store.isPinned(clip), let categoryID = store.firstCategory(for: clip)?.id {
            selection = .category(categoryID)
        } else {
            selection = .history
        }
        // Same-pane reveal (e.g. searching within History): neither store.clips
        // nor selection changes, so neither onChange fires. Defer one turn so
        // the query-clear refilter has applied, then resolve directly.
        Task { @MainActor in
            attemptPendingReveal()
        }
    }

    /// Completes a pending reveal once the target clip is present in the
    /// visible pane: selects it, anchors it (so DB pulses keep it in place),
    /// and lets the cursor scroll observer bring it into view. A clip that is
    /// no longer visible (older than the history window) surfaces a banner
    /// instead of failing silently.
    func attemptPendingReveal() {
        guard let target = pendingRevealClipID else { return }
        if let index = visibleClips.firstIndex(where: { $0.id == target }) {
            pendingRevealClipID = nil
            selectionFollowsTop = false
            commitCursor(index: index, published: [])
            // The commit anchors the clip at `index`; pin it to the revealed one.
            anchoredClipID = target
        } else if store.query.isEmpty {
            // Query already cleared and the pane still lacks the clip: it fell
            // out of the visible history window. Stop waiting and say so.
            pendingRevealClipID = nil
            showStatusBanner("Clip is older than the \(Self.displayLimit) most recent shown in History")
        }
    }

    // MARK: - Change handlers (kept out of `body` to keep it type-checkable)

    /// The visible list republished (DB pulse, delete, filing, new suggestions):
    /// keep the cursor on its clip, or on the neighbour row when the clip is gone.
    func handleClipsChanged() {
        let clips = visibleClips
        let newIDs = Set(clips.compactMap { $0.id })
        // One commit at the end: the cursor model writes only the flags and observed values that changed.
        let keptIDs = selectedClipIDs.intersection(newIDs)
        var prunedModel = rangeModel
        prunedModel.prune(keeping: newIDs)
        if prunedModel != rangeModel { rangeModel = prunedModel }
        let index = ResultSelectionPolicy.index(in: clips, anchor: anchoredClipID,
                                                followsTop: selectionFollowsTop, previousIndex: selectedIndex)
        let anchor = clips.indices.contains(index) ? clips[index].id : nil
        // The anchor is recomputed from the new list, so it is set here, not by the commit.
        // The commit also re-publishes the cursor clip when its content changed under the same id (edit, rename, OCR).
        cursor.commit(index: index, clips: clips, published: keptIDs, updateAnchor: false)
        cursor.prune(keeping: newIDs)
        if anchor != anchoredClipID { anchoredClipID = anchor }
        attemptPendingReveal()
    }

    func handleQueryChanged() {
        // A reveal clears the query to find its clip; that must not undo the reveal.
        if revealQueryGuard.consumeQueryChange() { pendingReturnShift = nil; return }
        // Suggestions cannot be searched; a typed query searches History.
        if SuggestionsQueryPolicy.redirectsToHistory(selection: selection, query: store.query) { selection = .history }
        // Every @State write below is guarded: a keystroke that changes nothing here must not re-evaluate the body.
        if !selectionFollowsTop { selectionFollowsTop = true }
        if pendingReturnShift != nil { pendingReturnShift = nil }
        // Same as syncRangeModel() then collapseToCursor().
        var collapsedModel = rangeModel
        collapsedModel.adopt(published: selectedClipIDs, cursor: selectedClip?.id)
        collapsedModel.collapseToCursor()
        if collapsedModel != rangeModel { rangeModel = collapsedModel }
        // Row 0 of the list as it is now; the results that land next re-resolve the cursor in handleClipsChanged.
        cursor.commit(index: 0, clips: visibleClips, published: [], updateAnchor: false)
    }

    func handleSelectionChanged(from oldValue: PanelSelection, to newValue: PanelSelection) {
        let previousFocus = focusTarget
        if isAutoOpeningSuggestions {
            isAutoOpeningSuggestions = false
        } else {
            userChangedSelection = true
        }
        // Opening the assistant carries the anchored text clip in as the
        // context chip. Resolve against the OUTGOING pane's clips because
        // `selection` (and thus visibleClips) has already switched. An
        // explicit "Open AI Assistant" set the clip itself; do not clobber it.
        if newValue == .assistant {
            if assistantContextExplicit {
                assistantContextExplicit = false
            } else {
                let outgoing = clips(for: oldValue)
                if outgoing.indices.contains(selectedIndex),
                   outgoing[selectedIndex].contentKind == .text {
                    assistantContextClip = outgoing[selectedIndex]
                }
            }
        }
        // Back to the new pane's top row; the old pane's anchor is stale here.
        let newClips = visibleClips
        cursor.commit(index: 0, clips: newClips, published: [], updateAnchor: false)
        let topID = newClips.first?.id
        if topID != anchoredClipID { anchoredClipID = topID }
        attemptPendingReveal()
        if let target = PanelFocusPolicy.afterPaneChange(
            previous: previousFocus, showsSearchField: SearchFieldPolicy.showsSearchField(for: newValue),
            hasClips: !visibleClips.isEmpty), !(target == .search && previousFocus == .search) {
            refocus(target)
        }
    }

    /// Hands focus to the clip list (sidebar Return, closed preview). A pane
    /// without clips keeps focus where it is.
    func focusList() {
        guard !visibleClips.isEmpty else { return }
        refocus(.list)
    }

    /// Re-applies focus after the focused view was replaced: the binding may
    /// already hold the value, so clear it first and set it on the next turn.
    func refocus(_ target: PanelFocusTarget) {
        focusTarget = nil
        Task { @MainActor in focusTarget = target }
    }

    /// Find Similar: show the new suggestions from their top row. Switching panes
    /// resets the cursor; from the Suggestions pane itself nothing else would.
    func showSimilarClips(to clip: Clip) {
        store.findSimilar(to: clip)
        cursor.reset()
        selection = .suggestions
    }

    // MARK: - Selection and actions

    var selectedClip: Clip? {
        let clips = visibleClips
        return clips.indices.contains(selectedIndex) ? clips[selectedIndex] : nil
    }

    /// Single-click selection with macOS modifier semantics, via the anchor+cursor
    /// range model (KEY-04):
    /// - Cmd: toggle this clip in/out of the multi-selection.
    /// - Shift: extend (or shrink) the range from the anchor to here.
    /// - Plain: collapse the selection onto this clip.
    /// `selectedIndex` follows the clicked row so Return-to-paste stays in sync.
    /// Focus moves to the list container, not back to search (KEY-06).
    func handleRowClick(_ clip: Clip, at index: Int, modifiers: EventModifiers) {
        guard let id = clip.id else { return }
        selectionFollowsTop = false
        syncRangeModel()
        if modifiers.contains(.command) {
            rangeModel.toggle(id)
        } else if modifiers.contains(.shift) {
            rangeModel.extend(to: id, order: visibleClips.compactMap(\.id))
        } else {
            rangeModel.reset(to: id)
        }
        commitCursor(index: index, published: rangeModel.published)
        navColumn = nil
        focusTarget = .list
    }

    func pasteSelected(shiftHeld: Bool) {
        // Multi-selection routes Return to the sequential batch paste so the
        // whole selection is honored, not just the anchored clip (audit: Return
        // pastes only the anchored clip even with multi-selection).
        let clips = actionableClips
        if clips.count >= 2 {
            guard !clips.isEmpty else { return }
            let asPlainText = settings.pastePlainTextByDefault != shiftHeld
            onPasteMany(clips, false, asPlainText)
            return
        }
        guard let clip = singleActionClip else { return }
        if shiftHeld {
            // Shift+Return always inverts the default paste mode (explicit paste).
            let asPlainText = settings.pastePlainTextByDefault != shiftHeld
            onPaste(clip, asPlainText)
        } else {
            // Plain Return follows the primary action (respects copy-only toggle).
            onPrimary(clip)
        }
    }
}
