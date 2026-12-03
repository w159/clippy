import SwiftUI
import AppKit

// Keyboard model for `ClipListView`: one key handler shared by the search field
// and the focusable list container (KEY-06), 2D grid navigation (KEY-03),
// range selection (KEY-04), Cmd+A/C/Z, two-stage Escape (PNL-11), Cmd+Option+1..9
// quick paste (FEAT-03), undoable deletes (KEY-11) and the event monitor.

extension ClipListView {
    /// Scroll anchor id at the top of the list (KEY-01).
    static let topAnchorID = "clip-list-top"

    // MARK: - Grid geometry

    /// Navigator for the current pane: real column count and section partition.
    func gridNavigator(for clips: [Clip]) -> GridNavigator {
        let columns = selection == .suggestions ? 1 : currentColumnCount()
        let lengths = selection == .suggestions ? [clips.count] : sections(for: clips).map { $0.rows.count }
        return GridNavigator(columns: columns, sectionLengths: lengths, pageRows: GridMetrics.pageRows(listHeight: listHeight, density: GridPreferences.shared.density))
    }

    /// Reconciles the range model with mutations that bypassed it.
    func syncRangeModel() {
        rangeModel.adopt(published: selectedClipIDs, cursor: selectedClip?.id)
    }

    /// Moves the cursor to `index`, extending or collapsing the selection.
    func moveCursor(to index: Int, extend: Bool) {
        let clips = visibleClips
        guard clips.indices.contains(index), let id = clips[index].id else { return }
        selectionFollowsTop = false
        syncRangeModel()
        if extend {
            rangeModel.extend(to: id, order: clips.compactMap(\.id))
        } else {
            rangeModel.reset(to: id)
        }
        selectedClipIDs = rangeModel.published
        selectedIndex = index
        // The cursor reached the last loaded History row: page in older history (the store ignores
        // the request in search mode, while a page is loading, and once the oldest clip is shown).
        if OlderHistoryPolicy.cursorTriggersLoad(selection: selection, query: store.query, cursorIndex: index,
                                                 visibleCount: clips.count, columns: currentColumnCount()) {
            store.requestOlderPage()
        }
    }

    /// Applies a navigation key.
    func navigate(_ move: GridNavigator.Move, extend: Bool) {
        let clips = visibleClips
        guard !clips.isEmpty else { return }
        let target = gridNavigator(for: clips).target(from: selectedIndex, move: move, stickyColumn: navColumn)
        switch move {
        case .up, .down, .pageUp, .pageDown: navColumn = target.column
        default: navColumn = nil
        }
        moveCursor(to: target.index, extend: extend)
    }

    // MARK: - Key handling

    /// Single entry point for keys from the search field and the list container.
    func handleKey(_ press: KeyPress, from source: PanelFocusTarget) -> KeyPress.Result {
        // The inline title field owns every key (typing, Return, Escape) while it is open.
        if renamingClipID != nil { return .ignored }
        let mods = press.modifiers
        let command = mods.contains(.command)
        let searchEditing = source == .search && !store.query.isEmpty

        if let move = navigationMove(for: press.key), !command, !mods.contains(.option) {
            // Left/Right/Home/End belong to the caret while the field has text.
            if searchEditing, [.left, .right, .home, .end].contains(move) { return .ignored }
            navigate(move, extend: mods.contains(.shift))
            return .handled
        }
        if press.key == .return, command {
            // From the search field Cmd+Return must neither toggle nor fall through to paste.
            switch SearchFieldShortcutPolicy.commandReturn(source: source) {
            case .toggleSelection:
                toggleCursorSelection()
                return .handled
            case .ignore:
                return .ignored
            }
        }
        if press.key == .tab { return moveFocusRing(from: source, backward: mods.contains(.shift)) }
        if let result = handleActionsKey(press) { return result }
        if press.key == .return {
            // Typed faster than the search debounce: paste the top result of
            // what is in the field, not of the previous query.
            if store.hasPendingSearch {
                pendingReturnShift = mods.contains(.shift)
                store.searchNow()
                return .handled
            }
            pasteSelected(shiftHeld: mods.contains(.shift))
            return .handled
        }
        if let result = handleQuickLookKey(press, source: source) { return result }
        if press.key == .escape {
            performEscape()
            return .handled
        }
        if command, press.key == .delete {
            // In the search field with text this is a text edit, not a clip delete.
            guard CommandDeletePolicy.deletesClips(source: source, query: store.query) else { return .ignored }
            let targets = actionableClips
            if targets.count >= 2 { requestBatchDelete() } else if let clip = targets.first { requestDelete(clip) } else { return .ignored }
            return .handled
        }
        if let digit = press.key.character.wholeNumberValue, (1...9).contains(digit), press.key.character.isNumber {
            return handleDigit(press, source: source)
        }
        if command { return handleCommandKey(press, source: source) }
        if source == .list, isPrintable(press) {
            typeIntoSearch(press.characters)
            return .handled
        }
        return .ignored
    }

    /// A printable key pressed while the list has focus starts or extends the
    /// search. The character goes through the search field's own editor in this
    /// same key event, so the first character takes the path every later one
    /// does. Writing store.query and moving focus afterwards raced SwiftUI's
    /// binding sync and the select-all on focus, and the second key replaced the
    /// first. Focus is left to AppKit: FocusState follows the responder, and
    /// setting focusTarget here would re-run the select-all.
    func typeIntoSearch(_ characters: String) {
        // The panel is nonactivating, so key-window lookups can miss it.
        let panels = ([NSApp.keyWindow as? PastePanel].compactMap { $0 })
            + NSApp.windows.compactMap { $0 as? PastePanel }.filter(\.isVisible)
        if panels.contains(where: { $0.insertIntoSearchField(characters) }) { return }
        // Search field unreachable: still keep the character.
        store.query += characters
        focusTarget = .search
        searchSelection = TextSelection(insertionPoint: store.query.endIndex)
    }

    /// Completes a Return that waited for the current query's results.
    func finishPendingReturn() {
        guard let shift = pendingReturnShift, !store.hasPendingSearch else { return }
        pendingReturnShift = nil
        // Stale results stay on screen when a search fails; never paste from them.
        guard store.searchError == nil else { return }
        if selectionFollowsTop { selectedIndex = 0 }
        pasteSelected(shiftHeld: shift)
    }

    private func navigationMove(for key: KeyEquivalent) -> GridNavigator.Move? {
        switch key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .home: return .home
        case .end: return .end
        case .pageUp: return .pageUp
        case .pageDown: return .pageDown
        default: return nil
        }
    }

    private func isPrintable(_ press: KeyPress) -> Bool {
        guard press.modifiers.isSubset(of: [.shift]), let scalar = press.characters.unicodeScalars.first,
              !press.characters.allSatisfy(\.isWhitespace) else { return false }
        return scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
    }

    private func handleDigit(_ press: KeyPress, source: PanelFocusTarget) -> KeyPress.Result {
        let mods = press.modifiers
        let digitChar = press.key.character
        let clips = visibleClips
        // Cmd+Option+1..9: quick paste of the Nth visible clip, in every pane.
        if mods.contains(.command), mods.contains(.option) {
            guard let index = QuickPasteMap.index(forDigit: digitChar, visibleCount: clips.count) else { return .handled }
            onPaste(clips[index], settings.pastePlainTextByDefault)
            return .handled
        }
        // Suggestions: bare digit pastes the Nth suggestion from the list; in the
        // search field it is text.
        if mods.isEmpty, SuggestionDigitPolicy.pastesSuggestion(selection: selection, source: source, query: store.query) {
            if let index = QuickPasteMap.index(forDigit: digitChar, visibleCount: clips.count) {
                onPaste(clips[index], settings.pastePlainTextByDefault)
            }
            return .handled
        }
        if mods.contains(.command), let digit = digitChar.wholeNumberValue {
            // Cmd+1 = History, Cmd+2... = the Nth category (existing behavior).
            if digit == 1 { selection = .history; return .handled }
            let index = digit - 2
            guard store.categories.indices.contains(index), let categoryID = store.categories[index].id else { return .ignored }
            selection = .category(categoryID)
            return .handled
        }
        if source == .list, isPrintable(press) {
            typeIntoSearch(press.characters)
            return .handled
        }
        return .ignored
    }

    private func handleCommandKey(_ press: KeyPress, source: PanelFocusTarget) -> KeyPress.Result {
        let fieldSelected = searchSelectionIsNonEmpty
        let shifted = press.modifiers.contains(.shift)
        switch press.key.character.lowercased().first ?? press.key.character {
        case "c" where shifted:
            if source == .search, fieldSelected { return .ignored }
            copyActionableClips(plainText: true)
            return .handled
        case "r" where shifted:
            return toggleKeyReveal() ? .handled : .ignored
        case "r":
            // While typing a query Cmd+R belongs to the field, like Cmd+C and Cmd+Z.
            guard SearchFieldShortcutPolicy.allowsRename(source: source, query: store.query) else { return .ignored }
            return beginRenameSelected() ? .handled : .ignored
        case "a":
            let target = SelectAllTarget.resolve(query: store.query, searchHasFocus: source == .search, fieldHasSelection: fieldSelected)
            guard target == .clips else { return .ignored }
            selectAllClips()
            return .handled
        case "c":
            if source == .search, fieldSelected { return .ignored }
            copyActionableClips()
            return .handled
        case "z":
            if source == .search, !store.query.isEmpty { return .ignored }
            return undoLastDelete() ? .handled : .ignored
        case "e":
            guard let clip = singleActionClip, clip.contentKind == .text else { return .ignored }
            // Cards hide Edit for sensitive clips; the keyboard must not open what the UI withholds.
            guard ClipEditPolicy.canEdit(kind: clip.contentKind, isSensitive: CardSensitivity.isSensitive(clip)) else {
                showStatusBanner("Sensitive clips can't be edited", severity: .info)
                return .handled
            }
            onEdit(clip)
            return .handled
        case "p":
            guard let clip = singleActionClip else { return .ignored }
            store.togglePin(clip)
            return .handled
        default:
            return .ignored
        }
    }

    private var searchSelectionIsNonEmpty: Bool {
        guard let selection = searchSelection else { return false }
        switch selection.indices {
        case .selection(let range): return !range.isEmpty
        case .multiSelection(let ranges): return !ranges.isEmpty
        @unknown default: return false
        }
    }

    // MARK: - Actions

    func selectAllClips() {
        syncRangeModel()
        rangeModel.selectAll(order: visibleClips.compactMap(\.id))
        selectedClipIDs = rangeModel.published
    }

    /// Two-stage Escape: multi-selection, then query, then the panel (PNL-11).
    func performEscape() {
        switch EscapeAction.next(hasMultiSelection: !selectedClipIDs.isEmpty, query: store.query,
                                 hideOnEscape: settings.hideOnEscape, panelPinned: settings.panelPinned) {
        case .clearSelection:
            syncRangeModel()
            rangeModel.collapseToCursor()
            selectedClipIDs = []
        case .clearQuery:
            store.query = ""
        case .hidePanel:
            onClose()
        case .stay:
            break
        }
    }

    /// Cmd+C: copy the selected clip(s) to the clipboard without pasting.
    func copyActionableClips(plainText: Bool = false) {
        let clips = actionableClips
        guard !clips.isEmpty else { return }
        if ClipCopyBridge.copy(clips, media: store.database.media, database: store.database, plainText: plainText) {
            let verb = plainText ? "Copied as plain text" : "Copied"
            showStatusBanner(clips.count == 1 ? verb : "\(verb): \(clips.count) clips", severity: .success)
        } else {
            showStatusBanner("Could not copy to the clipboard", severity: .failure)
        }
    }

    /// Deletes `clips` after snapshotting them for Cmd+Z. Callers that already
    /// took the snapshots pass them in so the media is not read twice.
    /// The banner and the undo entry follow the write (the store records undo only for clips that were
    /// really deleted), so a failed delete never shows "Deleted" or leaves a step that would duplicate a clip.
    func deleteWithUndo(_ clips: [Clip], snapshots prepared: [DeletedClipSnapshot]? = nil) {
        Task { @MainActor in
            let outcome = await store.deleteRecordingUndo(clips, prepared: prepared, buffer: ClipUndoBuffer.shared)
            guard let banner = DeleteBannerPolicy.banner(
                deleted: outcome.deletedCount, failed: outcome.failedCount, undoable: outcome.undoableCount,
                tooLarge: outcome.tooLargeCount, unreadable: outcome.unreadableCount) else { return }
            if banner.offersAction {
                showStatusBanner(banner.message, severity: banner.level.severity, actionTitle: "Undo") {
                    _ = undoLastDelete()
                }
            } else if outcome.deletedCount == 0 {
                showStatusBanner(banner.message, severity: banner.level.severity) {
                    deleteWithUndo(clips, snapshots: prepared)
                }
            } else {
                showStatusBanner(banner.message, severity: banner.level.severity)
            }
        }
    }

    /// Restores the most recent delete. False when there is nothing to undo. The result banner is shown
    /// after the write; on failure the clips that did not come back stay on the undo stack.
    @discardableResult
    func undoLastDelete() -> Bool {
        guard let batch = ClipUndoBuffer.shared.popLast() else { return false }
        let database = store.database
        Task { @MainActor in
            let outcome = await ClipUndoBuffer.shared.restoreBatch(batch, into: database)
            let banner = UndoBannerPolicy.banner(restored: outcome.restored, remaining: outcome.remaining,
                                                 categoryFailures: outcome.categoryFailures)
            if banner.offersAction {
                showStatusBanner(banner.message, severity: banner.level.severity) { _ = undoLastDelete() }
            } else {
                showStatusBanner(banner.message, severity: banner.level.severity)
            }
        }
        return true
    }

    // MARK: - Event monitor

    /// Right-click selects the clicked card first (unless already selected) and
    /// Cmd+Option reveals the quick-paste badges.
    func startEventMonitor() {
        eventMonitor.start(
            onRightMouseDown: {
                guard let id = hoveredClipID, !selectedClipIDs.contains(id),
                      let index = visibleClips.firstIndex(where: { $0.id == id }) else { return }
                moveCursor(to: index, extend: false)
            },
            onFlagsChanged: { flags in
                let held = flags.contains(.command) && flags.contains(.option)
                if held != quickPasteBadgesVisible { quickPasteBadgesVisible = held }
            }
        )
    }

    // MARK: - Card decorations

    /// Digit badge (1-9) shown on the first nine cards while Cmd+Option is held,
    /// plus the cursor ring on a multi-selection (KEY-04).
    @ViewBuilder
    func keyboardDecorations(index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            if selectedClipIDs.count >= 2, index == selectedIndex {
                // Match the cell's own shape: cards use the card radius, rows the control radius.
                RoundedRectangle(cornerRadius: GridPreferences.shared.density == .cards ? ClippyRadius.card : ClippyRadius.control,
                                 style: .continuous)
                    .strokeBorder(tokens.accent, lineWidth: 2)
            }
            if quickPasteBadgesVisible, index < 9 {
                KeyCap("\u{2325}\u{2318}\(index + 1)")
                    .padding(6)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Drag-out

extension ClipListView {
    /// Lazy drag payload for a card. The token keeps the existing in-app drop
    /// contracts ("clip:<id>" in History, "reorder:clip:<id>" in a category).
    /// Holding Option at drag start exports a text clip's real text instead.
    func dragItem(for clip: Clip, categoryID: Int64?) -> () -> ClipDragItem {
        let id = clip.id ?? -1
        let token = categoryID == nil ? "clip:\(id)" : "reorder:clip:\(id)"
        let media = store.database.media
        return {
            ClipDragItem.make(
                clip: clip, token: token, media: media,
                isSensitive: SensitiveContent.isSensitive(clip: clip),
                optionHeld: NSEvent.modifierFlags.contains(.option)
            )
        }
    }
}
