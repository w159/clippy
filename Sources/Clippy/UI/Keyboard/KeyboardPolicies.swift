import Foundation

/// What Escape does at this moment (PNL-11).
enum EscapeAction: Equatable {
    /// Drop a multi-selection (existing behavior, always first).
    case clearSelection
    /// First press with a query present: clear it.
    case clearQuery
    /// Nothing left to dismiss: hide the panel.
    case hidePanel
    /// Nothing left to dismiss, but the user turned Escape-closes-panel off or
    /// pinned the panel: Escape does nothing.
    case stay

    /// Two-stage Escape: selection, then query, then the panel (unless the
    /// "Escape closes the panel" setting is off or the panel is pinned).
    static func next(hasMultiSelection: Bool, query: String,
                     hideOnEscape: Bool = true, panelPinned: Bool = false) -> EscapeAction {
        if hasMultiSelection { return .clearSelection }
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .clearQuery }
        return hideOnEscape && !panelPinned ? .hidePanel : .stay
    }
}

/// Where a key goes while the command palette may be open. The palette takes focus only after it
/// appears, so keys that reach the list or the search field in that gap must not act on the list.
enum PaletteKeyRoute: Equatable {
    /// Escape with the palette open: close the palette, not the panel.
    case closePalette
    /// Any other key with the palette open: consume it (no paste, no hidden cursor movement).
    case swallow
    /// Palette closed: normal list handling.
    case pass

    static func route(paletteVisible: Bool, isEscape: Bool) -> PaletteKeyRoute {
        guard paletteVisible else { return .pass }
        return isEscape ? .closePalette : .swallow
    }
}

/// Cmd+1..9 quick paste: maps a digit to the Nth visible clip (FEAT-03).
enum QuickPasteMap {
    /// Zero-based clip index for a typed digit character, nil when not 1-9 or
    /// beyond `visibleCount`.
    static func index(forDigit digit: Character, visibleCount: Int) -> Int? {
        guard let value = digit.wholeNumberValue, (1...9).contains(value), value <= visibleCount else { return nil }
        return value - 1
    }
}

/// Where the main search field is meaningful (KEY-09).
enum SearchFieldPolicy {
    static func showsSearchField(for selection: PanelSelection) -> Bool {
        switch selection {
        case .history, .category, .suggestions: return true
        case .onePassword, .scripts, .assistant, .aiActions, .snippets, .pasteStack: return false
        }
    }
}

/// How a right-click on a card resolves against the current selection (KEY-07).
enum ContextMenuScope: Equatable {
    /// The card is part of a multi-selection: show batch actions.
    case batch
    /// Act on the clicked card alone; the view selects it first.
    case single

    static func resolve(clickedID: Int64?, multiSelection: Set<Int64>) -> ContextMenuScope {
        guard multiSelection.count >= 2, let clickedID, multiSelection.contains(clickedID) else { return .single }
        return .batch
    }
}

/// Which focus target holds keyboard input (KEY-06).
enum PanelFocusTarget: Hashable {
    case search, list
}

/// Decision for Cmd+A (KEY-05): text when the field is being edited, else clips.
enum SelectAllTarget: Equatable {
    case text, clips

    static func resolve(query: String, searchHasFocus: Bool, fieldHasSelection: Bool) -> SelectAllTarget {
        (searchHasFocus && (!query.isEmpty || fieldHasSelection)) ? .text : .clips
    }
}

/// Which Command shortcuts act on clips while the search field has focus. Cmd+C and Cmd+Z already
/// defer to the field; Cmd+R and Cmd+Return did not, so typing in search renamed or pasted a clip.
enum SearchFieldShortcutPolicy {
    /// What Cmd+Return does.
    enum CommandReturn: Equatable {
        /// Toggle the cursor row in or out of the multi-selection (list focus only).
        case toggleSelection
        /// Nothing: Cmd+Return in the search field must neither toggle nor paste.
        case ignore
    }

    static func commandReturn(source: PanelFocusTarget) -> CommandReturn {
        source == .list ? .toggleSelection : .ignore
    }

    /// Cmd+R renames the targeted clip unless the user is typing a query in the search field.
    static func allowsRename(source: PanelFocusTarget, query: String) -> Bool {
        !(source == .search && !query.isEmpty)
    }
}

/// Whether a clip can be edited. Cards hide Edit for sensitive clips, so the context menu,
/// Cmd+E and the palette must agree with them.
enum ClipEditPolicy {
    static func canEdit(kind: ClipContentKind, isSensitive: Bool) -> Bool {
        kind == .text && !isSensitive
    }
}

/// When the panel loads the next page of older history (browse mode only).
enum OlderHistoryPolicy {
    /// True when the cursor sits on the last loaded row of the History list and no search is active.
    /// `columns` widens "last row" for the grid, where Down lands anywhere on the final row.
    static func cursorTriggersLoad(selection: PanelSelection, query: String, cursorIndex: Int,
                                   visibleCount: Int, columns: Int = 1) -> Bool {
        guard selection == .history, visibleCount > 0, !HistoryPanePolicy.isSearching(query) else { return false }
        return cursorIndex >= visibleCount - max(columns, 1)
    }
}

/// Banner severity chosen by the keyboard/history policies below.
enum KeyboardBannerLevel: Equatable {
    case info, success, warning, failure

    var severity: PanelStatusSeverity {
        switch self {
        case .info: return .info
        case .success: return .success
        case .warning: return .warning
        case .failure: return .failure
        }
    }
}

/// Text and severity for a delete or undo result. `offersAction` means the banner carries a button
/// (Undo after a delete, Try Again after a failed undo).
struct KeyboardBanner: Equatable {
    let message: String
    let level: KeyboardBannerLevel
    let offersAction: Bool
}

/// Wording of the banner shown after a delete, once the write has finished.
enum DeleteBannerPolicy {
    /// `deleted`/`failed` count clips whose delete succeeded/failed, `undoable` how many of the
    /// deleted ones have an undo entry, `tooLarge`/`unreadable` why the others do not.
    /// Nil when nothing happened (the clips were already gone).
    static func banner(deleted: Int, failed: Int, undoable: Int, tooLarge: Int, unreadable: Int) -> KeyboardBanner? {
        guard deleted + failed > 0 else { return nil }
        if deleted == 0 {
            let what = failed == 1 ? "the clip" : "\(failed) clips"
            return KeyboardBanner(message: "Couldn't delete \(what). Nothing was removed.", level: .failure,
                                  offersAction: false)
        }
        var message = failed == 0
            ? "Deleted \(deleted == 1 ? "clip" : "\(deleted) clips")"
            : "Deleted \(deleted) of \(deleted + failed) clips; \(failed) couldn't be deleted"
        var level: KeyboardBannerLevel = failed == 0 ? .info : .warning
        let undoable = min(max(undoable, 0), deleted)
        if undoable < deleted {
            level = .warning
            message += undoable == 0 ? ". Undo isn't available" : ". Undo restores only \(undoable) of \(deleted)"
            var reasons: [String] = []
            if tooLarge > 0 { reasons.append("\(tooLarge) too large to keep for Undo") }
            if unreadable > 0 { reasons.append("\(unreadable) couldn't be read for Undo") }
            if !reasons.isEmpty { message += " (" + reasons.joined(separator: ", ") + ")" }
        }
        return KeyboardBanner(message: message, level: level, offersAction: undoable > 0)
    }
}

/// Wording of the banner shown after Cmd+Z, once the restore has finished.
enum UndoBannerPolicy {
    static func banner(restored: Int, remaining: Int, categoryFailures: Int) -> KeyboardBanner {
        if remaining > 0 {
            let message = restored == 0
                ? "Couldn't restore \(remaining == 1 ? "the clip" : "\(remaining) clips"). Undo is still available."
                : "Restored \(restored) of \(restored + remaining) clips; \(remaining) couldn't be restored. Undo is still available."
            return KeyboardBanner(message: message, level: .failure, offersAction: true)
        }
        let noun = restored == 1 ? "clip" : "\(restored) clips"
        if categoryFailures > 0 {
            let what = categoryFailures == 1 ? "1 category" : "\(categoryFailures) categories"
            return KeyboardBanner(message: "Restored \(noun), but \(what) couldn't be re-applied.", level: .warning,
                                  offersAction: false)
        }
        return KeyboardBanner(message: "Restored \(noun)", level: .success, offersAction: false)
    }
}
