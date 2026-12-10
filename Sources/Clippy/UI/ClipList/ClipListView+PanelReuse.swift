import SwiftUI

// The panel builds this view once and reuses it across show/hide (see `PanelController+Content`). A fresh
// view used to start from the initial value of every `@State` below; `resetForNewPresentation` restores
// those values explicitly. Writes are guarded: an unchanged value must not re-run `body`.

extension ClipListView {
    func presentationSnapshot() -> PanelResetSnapshot {
        PanelResetSnapshot(
            showsHistory: selection == .history,
            paletteVisible: paletteVisible,
            filtersExpanded: filtersExpanded,
            cursorIndex: selectedIndex,
            deletionPromptOpen: clipPendingDeletion != nil || batchDeletePending != nil || clipPendingKeystrokes != nil,
            query: store.query
        )
    }

    /// Resets for a presentation this list has not applied yet, then applies the launch request that waited for
    /// it. Idempotent per generation, so `onChange` and `onAppear` can both call it.
    func applyPendingPresentation() {
        let generation = PanelPresentation.shared.generation
        guard generation != appliedPresentation else { return }
        appliedPresentation = generation
        resetForNewPresentation()
        applyLaunchRequest()
    }

    /// Puts the view back to what a newly built panel showed: History pane, cursor on the top row, no
    /// selection, no overlays, alerts, sheets or status banner, and the search field focused.
    func resetForNewPresentation() {
        let before = presentationSnapshot()

        // Pane. The change handler must not count this as the user's choice (it would stop Smart
        // Suggestions auto-open), so flag it like an auto-open before writing.
        if selection != .history {
            isAutoOpeningSuggestions = true
            selection = .history
        }
        if userChangedSelection { userChangedSelection = false }
        if smartCollections.selectedID != nil { smartCollections.clear() }

        // Overlays, alerts and sheets.
        if paletteVisible { paletteVisible = false }
        if filtersExpanded { filtersExpanded = false }
        if categoryCreationClip != nil { categoryCreationClip = nil }
        if renamingClipID != nil { renamingClipID = nil }
        if revealedClipID != nil { revealedClipID = nil }
        dismissSheets()
        if features.smartClips != nil { features.smartClips = nil }

        // Banners, pending work and drag state.
        if statusItem != nil { statusItem = nil }
        if statusRetry != nil { statusRetry = nil }
        if dismissedWarningQuery != nil { dismissedWarningQuery = nil }
        if revealQueryGuard.armed { revealQueryGuard = RevealQueryGuard() }
        if pendingReturnShift != nil { pendingReturnShift = nil }
        if pendingRevealClipID != nil { pendingRevealClipID = nil }
        if draggingOverClipID != nil { draggingOverClipID = nil }
        if draggingOverTrailingClip { draggingOverTrailingClip = false }
        if searchFieldModel.selection != nil { searchFieldModel.selection = nil }

        // Cursor at the top, nothing selected, then re-seed it from the list that is shown now.
        selectionFollowsTop = false
        navColumn = nil
        anchoredClipID = nil
        if rangeModel != RangeSelectionModel() { rangeModel = RangeSelectionModel() }
        cursor.setQuickPasteVisible(false)
        cursor.reset()
        handleClipsChanged()

        // Focus in the search field (a fresh view focused it on appear).
        refocus(.search)

        PanelPresentation.shared.recordReset(before: before, after: presentationSnapshot())
    }

    /// Closes every alert and sheet this view presents. Runs when the panel hides and again on each show.
    func dismissSheets() {
        if clipPendingDeletion != nil { clipPendingDeletion = nil }
        if batchDeletePending != nil { batchDeletePending = nil }
        if clipPendingKeystrokes != nil { clipPendingKeystrokes = nil }
        if aiRunner.phase != .idle { aiRunner.reset() }
        if aiTargetClip != nil { aiTargetClip = nil }
        if aiInstructionAction != nil { aiInstructionAction = nil }
        if aiInstructionClip != nil { aiInstructionClip = nil }
        if !aiInstructionText.isEmpty { aiInstructionText = "" }
        if assistantContextClip != nil { assistantContextClip = nil }
        if assistantContextExplicit { assistantContextExplicit = false }
        if features.transformClip != nil { features.transformClip = nil }
        if features.translateClip != nil { features.translateClip = nil }
        if features.describeClip != nil { features.describeClip = nil }
    }
}
