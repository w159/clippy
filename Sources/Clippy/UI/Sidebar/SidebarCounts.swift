import Foundation

/// Every sidebar count for one `categoryPaneVersion` of a store, built in a single
/// pass over membership/clips so each badge is an O(1) lookup (see
/// `ClipStore.sidebarCountsSnapshot`).
struct SidebarCountsSnapshot: Equatable {
    /// `ClipStore.categoryPaneVersion` this snapshot was built at.
    var version: Int
    /// Clips filed in each category (the old `clipCount(inCategory:)`).
    var perCategory: [Int64: Int]
    /// Clips with no category membership (the History count while browsing).
    var unfiled: Int
    /// Every clip in `ClipStore.clips` (the History count while searching).
    var total: Int
}

/// Badge counts for the sidebar. The History count must equal what the History
/// pane displays (SBR-03): unfiled clips while browsing, every match (filed
/// included) while searching, per `HistoryPanePolicy`.
struct SidebarCounts: Equatable {
    /// Clips shown in the History pane.
    var historyCount: Int

    /// Counts clips the History pane would show: those with no category membership,
    /// or all of them (they are already the matches) while `query` is a search.
    static func displayedHistoryCount(clipIDs: [Int64?], membership: [Int64: Set<Int64>], query: String = "") -> Int {
        if HistoryPanePolicy.isSearching(query) { return clipIDs.count }
        return clipIDs.filter { id in id.map { (membership[$0] ?? []).isEmpty } ?? true }.count
    }

    /// Builds all counts at once: one pass over membership and one over the clip ids,
    /// replacing an O(membership) scan per category row and an O(clips) scan per pass.
    static func snapshot(clipIDs: [Int64?], membership: [Int64: Set<Int64>], version: Int) -> SidebarCountsSnapshot {
        var perCategory: [Int64: Int] = [:]
        for categories in membership.values {
            for categoryID in categories { perCategory[categoryID, default: 0] += 1 }
        }
        return SidebarCountsSnapshot(
            version: version, perCategory: perCategory,
            unfiled: displayedHistoryCount(clipIDs: clipIDs, membership: membership),
            total: clipIDs.count)
    }

    /// Counts what a category pane displays: every member while browsing, only the
    /// members matching `query` while searching (`ClipStore.clipsForCategory`).
    static func displayedCategoryCount(total: Int, query: String, matching: () -> Int) -> Int {
        HistoryPanePolicy.isSearching(query) ? matching() : total
    }

    /// Resolves a category's count from a store, mirroring `ClipListView.clips(for: .category)`.
    @MainActor
    static func displayedCategoryCount(store: ClipStore, categoryID: Int64) -> Int {
        displayedCategoryCount(total: store.clipCount(inCategory: categoryID), query: store.query,
                               matching: { store.clipsForCategory(categoryID).count })
    }

    /// Resolves the History count from a store, mirroring `ClipListView.clips(for: .history)`.
    /// O(1) on a cache hit: the store's snapshot is rebuilt only when clips/membership change.
    @MainActor
    static func displayedHistoryCount(store: ClipStore) -> Int {
        let snapshot = store.sidebarCountsSnapshot()
        return HistoryPanePolicy.isSearching(store.query) ? snapshot.total : snapshot.unfiled
    }
}
