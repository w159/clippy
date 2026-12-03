import Foundation
import GRDB

extension ClipStore {
    // MARK: - Category CRUD

    /// Category names for the editor's `existingNames` duplicate check
    /// (SBR-04). Pass `excluding` when renaming so a category does not collide
    /// with itself.
    func existingCategoryNames(excluding category: Category? = nil) -> [String] {
        categories.filter { $0.id != category?.id || category?.id == nil }.map(\.name)
    }

    /// Create a category, throwing `CategoryError` (empty/duplicate name) or the
    /// underlying database error (DAT-14).
    @discardableResult
    func tryCreateCategory(
        named name: String, colorHex: String, iconKind: CategoryIconKind, iconValue: String
    ) throws -> Category {
        try database.createCategory(
            named: name, colorHex: colorHex, iconKind: iconKind, iconValue: iconValue)
    }

    func tryUpdateCategory(_ category: Category) throws {
        try database.updateCategory(category)
    }

    func tryDeleteCategory(_ category: Category) throws {
        guard let id = category.id else { return }
        try database.deleteCategory(id: id)
    }

    /// Non-throwing wrapper kept for existing callers: failures are logged and
    /// published on `categoryError` instead of being swallowed.
    @discardableResult
    func createCategory(
        named name: String, colorHex: String, iconKind: CategoryIconKind, iconValue: String
    ) -> Category? {
        surface("createCategory") {
            try tryCreateCategory(named: name, colorHex: colorHex, iconKind: iconKind, iconValue: iconValue)
        }
    }

    func updateCategory(_ category: Category) {
        surface("updateCategory") { try tryUpdateCategory(category) }
    }

    /// Returns whether the delete happened, so callers record undo only after a real delete.
    @discardableResult
    func deleteCategory(_ category: Category) -> Bool {
        surface("deleteCategory") { try tryDeleteCategory(category) } != nil
    }

    /// Creates a category and files `clipID` into it through `fileClip`, so single-category mode
    /// is respected (a plain add left the clip in two categories).
    @discardableResult
    func createCategory(
        named name: String, colorHex: String, iconKind: CategoryIconKind, iconValue: String,
        filing clipID: Int64?
    ) -> Category? {
        guard let created = createCategory(named: name, colorHex: colorHex, iconKind: iconKind, iconValue: iconValue)
        else { return nil }
        if let clipID, let categoryID = created.id { fileClip(id: clipID, intoCategory: categoryID) }
        return created
    }

    /// Runs `body`, publishing any failure on `categoryError`.
    private func surface<T>(_ label: String, _ body: () throws -> T) -> T? {
        do {
            categoryError = nil
            return try body()
        } catch {
            ClippyLog.error("\(label) failed: \(error)", category: ClippyLog.storage)
            categoryError = error.localizedDescription
            return nil
        }
    }

    /// Move one category so it sits just before another (drag-to-reorder).
    func moveCategory(id: Int64, beforeCategoryID: Int64) {
        performWrite("moveCategory") { [database] in
            try database.moveCategory(id: id, before: beforeCategoryID)
        }
    }

    /// Clips for a category in user-defined sortOrder. Uses the categoryClipOrder
    /// map so the result is instantly consistent with the live observation.
    /// When a search query is active, the result is further filtered in-memory
    /// so the search bar scopes to the pane the user is viewing.
    func clipsForCategory(_ categoryID: Int64) -> [Clip] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The History search's hits for this very query (full text, OCR text, semantic
        // fusion). Read before the cache so the pane re-renders when the search lands.
        let searchHits = trimmed.isEmpty || completedQuery != trimmed ? [] : clips
        // Called several times per render (sections, counts, keyboard), so a
        // filtered pane is kept until the query or the data behind it changes.
        if !trimmed.isEmpty, let cache = categoryPaneCache, cache.query == trimmed,
            cache.version == categoryPaneVersion, let hit = cache.results[categoryID]
        {
            return hit
        }
        // Source from `recents` (every categorized clip, unconditionally) rather
        // than `clips` (overwritten by FTS search results): otherwise an active
        // global search query makes category members that do not match the query
        // vanish from their own category pane.
        let hitsByID = Dictionary(
            searchHits.compactMap { clip in clip.id.map { ($0, clip) } }, uniquingKeysWith: { first, _ in first })
        let ordered: [Clip]
        if let orderedIDs = categoryClipOrder[categoryID] {
            ordered = orderedIDs.compactMap { recentsByID[$0] ?? hitsByID[$0] }
        } else {
            ordered = recents.filter { membership[$0.id ?? -1]?.contains(categoryID) == true }
        }
        guard !trimmed.isEmpty else { return ordered }
        #if DEBUG
        ClipListRenderProbe.noteCategoryFilterRun()
        #endif
        let parsed = parsedQuery(trimmed)
        // A clip the History search found belongs here too, so both panes find the same clips.
        let filtered = ordered.filter { hitsByID[$0.id ?? -1] != nil || $0.matchesLocally(parsed) }
        if let cache = categoryPaneCache, cache.query == trimmed, cache.version == categoryPaneVersion {
            categoryPaneCache?.results[categoryID] = filtered
        } else {
            categoryPaneCache = (trimmed, categoryPaneVersion, [categoryID: filtered])
        }
        return filtered
    }

    /// The parsed form of `query`, reused until the query changes or a minute
    /// passes (relative dates such as `#yesterday` are resolved at parse time).
    /// Shared by the category filter, the warning notice and the chip row, so one keystroke parses once.
    func parsedQuery(_ query: String) -> ParsedQuery {
        if let last = localQueryParse, last.query == query, Date().timeIntervalSince(last.at) < 60 {
            return last.parsed
        }
        let parsed = ClipQueryParser.parse(query)
        localQueryParse = (query, parsed, Date())
        localQueryParseCount += 1
        return parsed
    }

    /// Move a clip to a new position within a category (drag-to-reorder).
    /// `targetClipID` is the clip the dragged one is dropped onto; pass nil to
    /// move to the end of the list.
    func moveClip(_ clipID: Int64, inCategory categoryID: Int64, before targetClipID: Int64?) {
        // Optimistic: republish the reordered ids immediately so the drop
        // animates without waiting on the DB write. The observation pulse that
        // follows the write recomputes the identical order (same reorderIDs
        // applied to the same list), so no visible correction occurs.
        if let current = categoryClipOrder[categoryID], current.contains(clipID) {
            let optimistic = reorderIDs(current, draggedID: clipID, before: targetClipID)
            categoryClipOrder[categoryID] = optimistic
            // A failed write leaves no observation pulse to correct the list, so put the old order back
            // (unless a pulse already replaced the optimistic one).
            performWrite("moveClip", rollback: { [weak self] in
                guard let self, self.categoryClipOrder[categoryID] == optimistic else { return }
                self.categoryClipOrder[categoryID] = current
            }) { [database] in
                try database.moveClip(clipID, inCategory: categoryID, before: targetClipID)
            }
            return
        }
        performWrite("moveClip") { [database] in
            try database.moveClip(clipID, inCategory: categoryID, before: targetClipID)
        }
    }


    // MARK: - Derived data

    /// Distinct source apps seen in history, for category icon pickers.
    var knownBundleIDs: [String] {
        var seen = Set<String>()
        return clips.compactMap(\.sourceAppBundleID).filter { seen.insert($0).inserted }
    }

    // MARK: - Membership queries

    func isPinned(_ clip: Clip) -> Bool {
        guard let id = clip.id else { return false }
        return !(membership[id] ?? []).isEmpty
    }

    func categoryIDs(for clip: Clip) -> Set<Int64> {
        guard let id = clip.id else { return [] }
        return membership[id] ?? []
    }

    /// Every sidebar count, rebuilt only when `categoryPaneVersion` moved (it bumps on any
    /// change to clips or membership). The sidebar redraws on every cursor move, and the
    /// old per-row scans were O(all membership) per category plus O(clips) for History.
    func sidebarCountsSnapshot() -> SidebarCountsSnapshot {
        // Read the observed inputs even on a hit (both O(1), copy-on-write) so a view that
        // only calls this still re-renders when clips or membership change.
        _ = membership
        _ = clips
        let version = categoryPaneVersion
        if let cached = sidebarCountsCache, cached.version == version { return cached }
        #if DEBUG
        ClipListRenderProbe.noteSidebarCountsBuild()
        #endif
        let built = SidebarCounts.snapshot(clipIDs: clips.map(\.id), membership: membership, version: version)
        sidebarCountsCache = built
        return built
    }

    func clipCount(inCategory categoryID: Int64) -> Int {
        sidebarCountsSnapshot().perCategory[categoryID] ?? 0
    }
}
