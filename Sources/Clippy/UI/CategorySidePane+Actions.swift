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
        guard renamingID == nil else { return .ignored }
        // The sidebar documents Cmd+Z for category delete/reorder; nothing handled it before.
        if SidebarShortcut.isUndo(characters: press.characters, modifiers: press.modifiers) {
            guard undo.canUndo else { return .ignored }
            undo.undo()
            return .handled
        }
        if press.characters == "\u{F705}" {
            guard case .category(let categoryID)? = focus, let category = store.categories.first(where: { $0.id == categoryID }) else { return .ignored }
            beginRename(category)
            return .handled
        }
        switch press.key {
        case .upArrow: focus = SidebarNavigation.step(in: orderedRows, from: focus, delta: -1)
        case .downArrow: focus = SidebarNavigation.step(in: orderedRows, from: focus, delta: 1)
        case .return, .space: guard let row = focus else { return .ignored }; activate(row)
        case .tab:
            // Tab ring: sidebar, search, list. Shift+Tab goes back to the list.
            if press.modifiers.contains(.shift) { PanelFocusRequest.shared.requestList() } else { PanelFocusRequest.shared.request() }
        case .delete, .deleteForward:
            guard case .category(let categoryID)? = focus, let category = store.categories.first(where: { $0.id == categoryID }) else { return .ignored }
            categoryToDelete = category
        default: return .ignored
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
