import AppKit
import SwiftUI

extension CategorySidePane {
    /// Rows in visual order, for arrow-key navigation.
    var orderedRows: [SidebarRowID] {
        var rows: [SidebarRowID] = isOpen(.library) ? [.history] : []
        if isOpen(.categories) { rows += store.categories.compactMap { $0.id.map { SidebarRowID.category($0) } } }
        if isOpen(.tools) { rows += SidebarTool.visible(onePassword: settings.onePasswordEnabled, suggestions: settings.suggestionsEnabled, ai: settings.aiEnabled).map(\.rowID) }
        rows.append(.newCategory)
        return rows
    }

    // MARK: - Keyboard

    /// Arrows move, Return/Space activate, F2 renames, Delete confirms, Cmd+Z undoes.
    func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let command = SidebarKeyCommand.resolve(
            key: press.key, characters: press.characters, modifiers: press.modifiers, focus: focus,
            rows: orderedRows, categoryIDs: Set(store.categories.compactMap(\.id)),
            canUndo: undo.canUndo, isRenaming: renamingID != nil)
        switch command {
        case .ignored: return .ignored
        case .undo: undo.undo()
        case .rename(let categoryID):
            guard let category = store.categories.first(where: { $0.id == categoryID }) else { return .ignored }
            beginRename(category)
        case .moveFocus(let row): focus = row
        case .activate(let row): activate(row)
        // Tab ring: sidebar, search, list. Shift+Tab goes back to the list.
        case .tabBackward: PanelFocusRequest.shared.requestList()
        case .tabForward: PanelFocusRequest.shared.request()
        case .confirmDelete(let categoryID):
            guard let category = store.categories.first(where: { $0.id == categoryID }) else { return .ignored }
            categoryToDelete = category
        }
        return .handled
    }

    /// Puts keyboard focus on the row of the current pane (Tab ring entry).
    func focusSelectedRow() {
        switch selection {
        case .category(let categoryID): focus = .category(categoryID)
        default: focus = SidebarTool.allCases.first { $0.selection == selection }?.rowID ?? .history
        }
    }

    func activate(_ row: SidebarRowID) {
        defer { if row != .newCategory { PanelFocusRequest.shared.requestList() } }
        switch row {
        case .history: selection = .history
        case .category(let categoryID): selection = selection == .category(categoryID) ? .history : .category(categoryID)
        case .newCategory: isCreating = true
        default:
            if let tool = SidebarTool.allCases.first(where: { $0.rowID == row }) { selection = selection == tool.selection ? .history : tool.selection }
        }
    }

    // MARK: - Rename

    func beginRename(_ category: Category) {
        renameDraft = category.name
        renameDuplicate = false
        renamingID = category.id
    }

    func cancelRename() {
        let restore = renamingID
        renamingID = nil
        renameDuplicate = false
        if let restore { focus = .category(restore) }
    }

    func commitRename(_ category: Category, focusLost: Bool = false) {
        guard renamingID == category.id else { return }
        let isDuplicate = store.existingCategoryNames(excluding: category)
            .contains(where: { $0.caseInsensitiveCompare(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame })
        switch CategoryRenameOutcome.resolve(draft: renameDraft, original: category.name,
                                             isDuplicate: isDuplicate, focusLost: focusLost) {
        case .cancel:
            cancelRename()
        case .rejectDuplicate:
            renameDuplicate = true
        case .save(let name):
            var updated = category
            updated.name = name
            store.updateCategory(updated)
            cancelRename()
        }
    }

    // MARK: - Delete

    func confirmDelete() {
        guard let category = categoryToDelete, let categoryID = category.id else { categoryToDelete = nil; return }
        let members = store.membership.filter { $0.value.contains(categoryID) }.keys.sorted()
        let order = store.categories.compactMap(\.id)
        categoryToDelete = nil
        // Undo is recorded only after the delete succeeded; a failed delete publishes its error and changes nothing.
        guard undo.delete(category, orderBefore: order, members: members) else { return }
        if selection == .category(categoryID) { selection = .history }
    }

    // MARK: - Drops

    /// Executes a classified drop; returns whether it was accepted.
    func performDrop(_ action: SidebarDropAction) -> Bool {
        dragState.end()
        switch action {
        case .ignore:
            return false
        case .fileClips(let clipIDs, let categoryID):
            for clipID in clipIDs { store.fileClip(id: clipID, intoCategory: categoryID) }
        case .unfileClips(let clipIDs):
            for clipID in clipIDs {
                guard let clip = store.recentsByID[clipID] else { continue }
                for categoryID in store.categoryIDs(for: clip) { store.setClip(clip, inCategory: categoryID, false) }
            }
        case .reorderCategory(let draggedID, let targetID):
            let order = store.categories.compactMap(\.id)
            // A drop that leaves the order unchanged is not an undoable change.
            if CategoryUndo.movedOrder(order, moving: draggedID, before: targetID) != order {
                undo.recordReorder(orderBefore: order)
            }
            store.moveCategory(id: draggedID, beforeCategoryID: targetID)
        }
        return true
    }
}

/// What a sidebar key press does, decided without touching view state so it can be unit tested.
enum SidebarKeyCommand: Equatable {
    case ignored
    case undo
    case rename(Int64)
    case moveFocus(SidebarRowID?)
    case activate(SidebarRowID)
    case tabForward
    case tabBackward
    case confirmDelete(Int64)

    /// Arrows move, Return/Space activate, F2 renames, Delete confirms, Cmd+Z undoes, Tab cycles the focus ring.
    static func resolve(key: KeyEquivalent, characters: String, modifiers: EventModifiers, focus: SidebarRowID?,
                        rows: [SidebarRowID], categoryIDs: Set<Int64>, canUndo: Bool, isRenaming: Bool) -> SidebarKeyCommand {
        guard !isRenaming else { return .ignored }
        if SidebarShortcut.isUndo(characters: characters, modifiers: modifiers) { return canUndo ? .undo : .ignored }
        if characters == "\u{F705}" {
            guard case .category(let categoryID)? = focus, categoryIDs.contains(categoryID) else { return .ignored }
            return .rename(categoryID)
        }
        switch key {
        case .upArrow: return .moveFocus(SidebarNavigation.step(in: rows, from: focus, delta: -1))
        case .downArrow: return .moveFocus(SidebarNavigation.step(in: rows, from: focus, delta: 1))
        case .return, .space:
            guard let focus else { return .ignored }
            return .activate(focus)
        case .tab: return modifiers.contains(.shift) ? .tabBackward : .tabForward
        case .delete, .deleteForward:
            guard case .category(let categoryID)? = focus, categoryIDs.contains(categoryID) else { return .ignored }
            return .confirmDelete(categoryID)
        default: return .ignored
        }
    }
}
