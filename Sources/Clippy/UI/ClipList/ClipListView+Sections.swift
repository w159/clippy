import SwiftUI
import AppKit

// Timeline sectioning for `ClipListView`: date-bucket section grouping,
// section titles, column-count math, per-card metadata precompute and the
// sectioned list itself.

extension ClipListView {
    // MARK: - Sectioned list

    struct Section: Identifiable {
        let id: String
        let title: String
        let rows: [(index: Int, clip: Clip)]
    }

    /// Takes the clip snapshot from `sectionedList` so `visibleClips` (a store
    /// filter/join) is evaluated once per redraw, not once per consumer.
    ///
    /// Memoized per (pane, query, store data version, header setting, day): a cursor move
    /// changes none of them, so Up/Down no longer regroups and re-titles every clip.
    /// `clips` must be this pane's `visibleClips`.
    func sections(for clips: [Clip]) -> [Section] {
        guard isMemoizablePane else { return computeSections(for: clips) }
        let key = SectionsCache.SectionsKey(
            selection: selection, query: paneQuery(for: selection), version: store.categoryPaneVersion, count: clips.count,
            headers: settings.showSectionHeaders, day: Calendar.current.startOfDay(for: Date()))
        if let hit = sectionsCache.sections(for: key) { return hit }
        let result = computeSections(for: clips)
        sectionsCache.storeSections(result, for: key)
        return result
    }

    /// History and category panes are the ones whose clips `VisibleClipsCache` memoizes by store version.
    private var isMemoizablePane: Bool {
        switch selection {
        case .history, .category: return features.smartClips == nil
        default: return false
        }
    }

    private func computeSections(for clips: [Clip]) -> [Section] {
        let rows = Array(clips.enumerated()).map { (index: $0.offset, clip: $0.element) }
        // Date headers only make sense for the chronological history.
        // Search results are in relevance order: date headers would repeat.
        guard settings.showSectionHeaders, selection == .history,
            !HistoryPanePolicy.isSearching(store.completedQuery)
        else {
            return [Section(id: "all", title: "", rows: rows)]
        }

        var grouped: [(title: String, rows: [(index: Int, clip: Clip)])] = []
        for row in rows {
            let title = sectionTitle(for: row.clip)
            if let last = grouped.indices.last, grouped[last].title == title {
                grouped[last].rows.append(row)
            } else {
                grouped.append((title: title, rows: [row]))
            }
        }
        // The first section keeps the id the unsectioned list uses ("all"), so the rows survive the regroup when the
        // search results land (date headers drop out): ForEach keeps a section's rows only while its id is unchanged,
        // and a new id re-created every visible row, its decorations and its menu gate.
        return grouped.enumerated().map { offset, group in
            Section(id: offset == 0 ? "all" : group.title, title: group.title, rows: group.rows)
        }
    }

    /// Maps a clip to its date bucket; see `TimelineBucket`.
    func sectionTitle(for clip: Clip) -> String {
        TimelineBucket.title(for: clip.createdAt)
    }

    /// Density and column preferences are observed by `GridPreferencesReader`;
    /// the column count comes from the real width inside a GeometryReader so the
    /// first render is already correct (LAY-04). Row densities always use one column, so they skip the
    /// `GeometryReader`: its content re-runs on every height change (chip row appearing) and rebuilt the list.
    var sectionedList: some View {
        // One stamp per evaluation of this property, which happens only in the panel body: the builder below re-runs
        // when the panel body did, never for a size change that leaves the column count alone.
        let stamp = listBuildStamp.next()
        return GridPreferencesReader { prefs in
            if prefs.density == .cards {
                GeometryReader { geometry in
                    // The list builder uses the width only for the column count. A `GeometryReader` re-runs its content for
                    // any size change, and the chip row appearing under the first typed character (animated over several
                    // frames) changes the list's height; `ListBuildGate` keeps those frames out of the builder and the rows.
                    let width = geometry.size.width
                    let columns = GridMetrics.columnCount(forWidth: width, preferred: prefs.columnMode, density: prefs.density)
                    ListBuildGate(key: ListBuildKey(stamp: stamp, columns: columns, density: prefs.density)) {
                        sectionedListBody(width: width, prefs: prefs)
                    }
                    .equatable()
                }
            } else {
                // `columnCount` ignores the width for every density but cards, so 0 yields the same single column.
                ListBuildGate(key: ListBuildKey(stamp: stamp, columns: 1, density: prefs.density)) {
                    sectionedListBody(width: 0, prefs: prefs)
                }
                .equatable()
            }
        }
    }

    func sectionedListBody(width: CGFloat, prefs: GridPreferences) -> some View {
        let columns = GridMetrics.columnCount(forWidth: width, preferred: prefs.columnMode, density: prefs.density)
        let gridItems = Array(repeating: GridItem(.flexible(), spacing: GridMetrics.spacing), count: columns)
        // Snapshot the visible clips once per body evaluation: sections,
        // metadata, the trailing-drop guard, and the footer all previously
        // re-ran the visibleClips filter/join within a single redraw.
        let clips = visibleClips
        // Precompute per-clip membership/pinned/category lookups once per redraw
        // and pass into each card, instead of re-running store.isPinned /
        // store.categories.filter / store.firstCategory per card per body
        // (audit: per-card store membership queries re-run every redraw).
        let metadata = cardMetadata(for: clips)
        // Settings the rows need, read once per list build (each AppSettings read hits UserDefaults).
        let rowEnv = RowEnvironment(settings: settings, density: prefs.density)
        #if DEBUG
        ClipListRenderProbe.noteList()
        #endif
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: GridMetrics.rowSpacing, pinnedViews: []) {
                    Color.clear.frame(height: 0).id(Self.topAnchorID)
                    ForEach(sections(for: clips)) { section in
                        if !section.title.isEmpty {
                            sectionHeader(section.title, count: section.rows.count)
                        }
                        if columns > 1 {
                            LazyVGrid(columns: gridItems, alignment: .leading, spacing: GridMetrics.spacing) {
                                ForEach(section.rows, id: \.clip.id) { row in
                                    card(for: row.clip, at: row.index, metadata: metadata, env: rowEnv)
                                }
                            }
                        } else {
                            ForEach(section.rows, id: \.clip.id) { row in
                                card(for: row.clip, at: row.index, metadata: metadata, env: rowEnv)
                            }
                        }
                    }
                    // Audit finding: drag-to-reorder could not drop a clip past
                    // the last clip in a category pane (the per-row destination
                    // only inserts before a target). This trailing target lands
                    // drops past the end and appends via moveClip(before: nil).
                    // History pane has no within-list reorder, so it is excluded.
                    if let categoryID = activeCategoryID, !clips.isEmpty {
                        trailingClipDropZone(inCategory: categoryID)
                    }
                    // Own host: the foot reads the paging state (`hasMoreOlder`, `olderLoadError`) and the result count, which
                    // change after the list is built; read in this builder they re-ran it and every row.
                    if selection == .history { LiveQueryHost { historyFooter(shownCount: clips.count) } }
                }
                .padding(GridMetrics.listPadding)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                if listMetrics.width != width { listMetrics.width = width }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                listMetrics.height = height
            }
            // KEY-01: every query, filter or pane change resets to the top so a
            // filtered list can never appear blank behind a stale scroll offset.
            .onChange(of: selection) { _, _ in proxy.scrollTo(Self.topAnchorID, anchor: .top) }
            // A reused panel shows at the top: its scroll offset belonged to the previous presentation.
            .onChange(of: PanelPresentation.shared.generation) { _, _ in
                Task { @MainActor in proxy.scrollTo(Self.topAnchorID, anchor: .top) }
            }
            // KEY-06: the list itself takes focus and handles navigation keys.
            .focusable()
            .focusEffectDisabled()
            .focused($focusTarget, equals: .list)
            .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press, from: .list) }
            // Cursor moves scroll through a host that observes the cursor, so this builder does not. The model's
            // commit keeps the anchor id in sync (a DB pulse re-indexes onto the same clip instead of jumping).
            .background { CursorScrollObserver(cursor: cursor, proxy: proxy) }
            .background { QueryScrollObserver(store: store, proxy: proxy) }
        }
    }

    /// List foot of the History pane: tells the user the list is capped, pages older clips in while
    /// it is on screen (browse mode only) and shows a failed page with Retry.
    @ViewBuilder
    func historyFooter(shownCount: Int) -> some View {
        if store.clips.count >= Self.displayLimit {
            VStack(spacing: 4) {
                if HistoryPanePolicy.isSearching(store.completedQuery) {
                    footerNote("Showing \(shownCount) most recent")
                } else if let error = store.olderLoadError {
                    HStack(spacing: 8) {
                        footerNote(error)
                        Button("Retry") { store.retryOlder() }
                            .buttonStyle(.link)
                            .font(PanelTypography.micro(settings))
                    }
                } else if store.hasMoreOlder {
                    footerNote("Showing \(shownCount) most recent \u{00B7} loading older clips\u{2026}")
                } else {
                    footerNote("Showing all \(shownCount) clips")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            // The foot coming on screen is the scroll trigger; the store chains pages while it stays visible.
            .onAppear { store.setOlderFooterVisible(true) }
            .onDisappear { store.setOlderFooterVisible(false) }
            // `resetOlder` cleared footerVisible on hide; a foot still in the hierarchy would not fire onAppear
            // again, so each applied presentation recreates it and the trigger re-arms.
            .id(appliedPresentation)
        }
    }

    private func footerNote(_ text: String) -> some View {
        Text(text)
            .font(PanelTypography.micro(settings))
            .foregroundStyle(tokens.textSecondary)
    }

    /// Column count for the last measured list width; used by keyboard navigation.
    func currentColumnCount() -> Int {
        let prefs = GridPreferences.shared
        return GridMetrics.columnCount(forWidth: listMetrics.width, preferred: prefs.columnMode, density: prefs.density)
    }

    /// Per-clip lookups derived once per redraw so the card builder can do O(1)
    /// lookups instead of re-querying the store for every card.
    struct CardMetadata {
        let isPinned: Bool
        let categoryColors: [Color]
        let pinnedCategory: Category?
    }

    /// Memoized like `sections(for:)`, plus the category list (color or order edits). Sensitivity is
    /// deliberately not part of it: an override can flip without bumping the store version, and
    /// `CardSensitivity.isSensitive` is already cached per clip.
    func cardMetadata(for clips: [Clip]) -> [Int64: CardMetadata] {
        guard isMemoizablePane else { return computeCardMetadata(for: clips) }
        let key = SectionsCache.MetadataKey(
            selection: selection, query: paneQuery(for: selection), version: store.categoryPaneVersion, count: clips.count,
            categories: store.categories)
        if let hit = sectionsCache.metadata(for: key) { return hit }
        let result = computeCardMetadata(for: clips)
        sectionsCache.storeMetadata(result, for: key)
        return result
    }

    private func computeCardMetadata(for clips: [Clip]) -> [Int64: CardMetadata] {
        var map: [Int64: CardMetadata] = [:]
        for clip in clips {
            guard let id = clip.id else { continue }
            // One membership lookup per clip. The previous shape re-fetched the
            // Set inside the filter closure (per category, per clip) and then
            // again for isPinned and firstCategory: O(clips x categories) Set
            // copies per redraw.
            let memberIDs = store.categoryIDs(for: clip)
            let memberCats = store.categories.filter { category in
                category.id.map(memberIDs.contains) ?? false
            }
            map[id] = CardMetadata(
                isPinned: !memberIDs.isEmpty,
                categoryColors: memberCats.map { Color(hexString: $0.colorHex) },
                // categories is already (sortOrder, createdAt) ordered, so the
                // first member matches store.firstCategory(for:).
                pinnedCategory: memberCats.first
            )
        }
        return map
    }

    /// Section header: sentence-case title with a quiet count; no rule line.
    func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Single-entry memos for `ClipListView.sections(for:)` and `cardMetadata(for:)`. A reference
/// type so filling it during `body` is not a state write (same pattern as `VisibleClipsCache`).
final class SectionsCache {
    struct SectionsKey: Equatable {
        let selection: PanelSelection
        let query: String
        let version: Int
        let count: Int
        let headers: Bool
        let day: Date
    }

    struct MetadataKey: Equatable {
        let selection: PanelSelection
        let query: String
        let version: Int
        let count: Int
        let categories: [Category]
    }

    private var sectionsKey: SectionsKey?
    private var cachedSections: [ClipListView.Section] = []
    private var metadataKey: MetadataKey?
    private var cachedMetadata: [Int64: ClipListView.CardMetadata] = [:]
    /// Test seam: how many times each memo was refilled.
    private(set) var sectionsMissCount = 0
    private(set) var metadataMissCount = 0

    func sections(for key: SectionsKey) -> [ClipListView.Section]? { sectionsKey == key ? cachedSections : nil }

    func storeSections(_ sections: [ClipListView.Section], for key: SectionsKey) {
        sectionsMissCount += 1
        sectionsKey = key
        cachedSections = sections
    }

    func metadata(for key: MetadataKey) -> [Int64: ClipListView.CardMetadata]? { metadataKey == key ? cachedMetadata : nil }

    func storeMetadata(_ metadata: [Int64: ClipListView.CardMetadata], for key: MetadataKey) {
        metadataMissCount += 1
        metadataKey = key
        cachedMetadata = metadata
    }
}

/// Hands out a new number per panel-body evaluation. A reference type so taking one is not a state write (same
/// pattern as `VisibleClipsCache`).
final class ListBuildStamp {
    private var value = 0

    func next() -> Int {
        value &+= 1
        return value
    }
}

/// What makes the list builder's output differ from the last one when the panel body did not re-run.
struct ListBuildKey: Equatable {
    let stamp: Int
    let columns: Int
    let density: ClipDensity

    #if DEBUG
    /// `<stamp>/<columns>/<density>` for the gate diagnostics.
    var debugLabel: String { "\(stamp)/\(columns)/\(density)" }
    #endif
}

/// Runs `content` in its own body, and skips it when only a parent re-evaluation (a `GeometryReader` size change)
/// left `key` equal. Observable reads inside `content` still invalidate this body: `==` only filters input changes.
struct ListBuildGate<Content: View>: View, @MainActor Equatable {
    let key: ListBuildKey
    private let content: () -> Content

    init(key: ListBuildKey, @ViewBuilder content: @escaping () -> Content) {
        self.key = key
        self.content = content
        #if DEBUG
        ClipListRenderProbe.gateInits += 1
        #endif
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        let equal = lhs.key == rhs.key
        #if DEBUG
        ClipListRenderProbe.gateEqualsCalls += 1
        if !equal { ClipListRenderProbe.gateEqualsFalse += 1 }
        if ClipListRenderProbe.printChanges {
            print("GATEEQ lhs=\(lhs.key.debugLabel) rhs=\(rhs.key.debugLabel) -> \(equal)")
        }
        #endif
        return equal
    }

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.logChanges(Self.self)
        let _ = {
            if ClipListRenderProbe.printChanges { print("GATEBODY key=\(key.debugLabel)") }
        }()
        #endif
        content()
    }
}

/// Observes `GridPreferences` so only the list body re-renders on a density or
/// column change; the parent view does not need to observe it.
struct GridPreferencesReader<Content: View>: View {
    private let prefs = GridPreferences.shared
    private let content: (GridPreferences) -> Content

    init(@ViewBuilder content: @escaping (GridPreferences) -> Content) {
        self.content = content
    }

    var body: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.logChanges(Self.self)
        #endif
        content(prefs)
    }
}

