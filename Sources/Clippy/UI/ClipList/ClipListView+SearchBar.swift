import SwiftUI
import AppKit

// Header search area for `ClipListView`: the search field with placeholder and
// grammar hint, the inline query-warning notice and the filter chips row.

/// Memo for the search-bar values that need a query parse or a scan of every clip. The panel body
/// re-evaluates on every cursor move; these only change with the query, the categories or the clips.
/// One entry per value, main-actor only; the panel shows a single store at a time.
@MainActor
final class SearchExtrasMemo {
    static let shared = SearchExtrasMemo()

    /// Cheap identity of the loaded clips: the store bumps `categoryPaneVersion` whenever its clips,
    /// membership or completed query change.
    struct ClipsStamp: Equatable {
        let version: Int
        let count: Int
        let firstID: Int64?
        let lastID: Int64?
    }

    private var warningsQuery: String?
    private var warningsValue: [String] = []
    private var filterQuery: String?
    private var filterCategories: [Category] = []
    private var filterValue = false
    private var appsStamp: ClipsStamp?
    private var appsValue: [String] = []

    init() {}

    /// `SearchWarnings.messages(for:)`, parsed once per distinct query. `parse` lets the panel hand in the store's
    /// memoized parse, so the warnings and the chip row of one keystroke share a single parse.
    func warnings(for query: String, parse: (String) -> ParsedQuery = { ClipQueryParser.parse($0) }) -> [String] {
        if warningsQuery == query { return warningsValue }
        let value = query.isEmpty ? [] : parse(query).warnings.map(\.message)
        warningsQuery = query
        warningsValue = value
        return value
    }

    /// Whether `query` carries filter tokens, parsed once per distinct query and category list.
    func hasActiveFilters(query: String, categories: [Category]) -> Bool {
        if filterQuery == query, filterCategories == categories { return filterValue }
        let value = !Self.filterEditor(categories: categories).filter(of: query).isEmpty
        filterQuery = query
        filterCategories = categories
        filterValue = value
        return value
    }

    /// Distinct source-app names, sorted for display; recomputed only when `stamp` changes.
    func appNames(stamp: ClipsStamp, clips: [Clip]) -> [String] {
        if appsStamp == stamp { return appsValue }
        let value = Self.distinctAppNames(in: clips)
        appsStamp = stamp
        appsValue = value
        return value
    }

    /// The unmemoized computation behind `appNames`.
    static func distinctAppNames(in clips: [Clip]) -> [String] {
        Array(Set(clips.compactMap(\.sourceAppName))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Chip editor that resolves `in:` names against `categories`.
    static func filterEditor(categories: [Category]) -> SearchChipEditor {
        SearchChipEditor(
            categoryID: { name in categories.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id },
            categoryName: { id in categories.first { $0.id == id }?.name },
            appNames: []
        )
    }
}

extension ClipListView {
    // MARK: - Header

    /// The search field with the panel-focus wiring, shown in the merged header row.
    var headerSearchField: some View {
        // Own host: the field reads the live text, and `PanelHeaderView` builds its `search` content eagerly, inside
        // the panel body. Without the host every keystroke re-ran that body.
        LiveQueryHost { searchField }
            .onAppear { focusTarget = .search }
            // PNL-04: an already-visible panel focuses the field instead of rebuilding.
            .onChange(of: PanelFocusRequest.shared.token) { _, _ in focusTarget = .search }
            .onChange(of: PanelFocusRequest.shared.listToken) { _, _ in focusList() }
    }

    /// True when the warning notice or the chip row needs space under the header.
    var showsSearchExtras: Bool { !searchWarnings.isEmpty || showsFilterRow }

    /// Warning notice and filter chips stacked under the header.
    @ViewBuilder
    var searchBar: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.noteSearchBar()
        #endif
        VStack(alignment: .leading, spacing: 2) {
            if !searchWarnings.isEmpty { searchNotice }
            if showsFilterRow {
                SearchChipsRow(query: $store.query, categories: store.categories, appNames: knownAppNames,
                               parsed: store.parsedQuery(store.query))
                    .frame(height: 24)
                    .transition(.opacity)
            }
        }
        .animation(ClippyMotion.animation(.quick, reduce: reduceMotion), value: showsFilterRow)
        .padding(.horizontal, designTokens.metrics.space.three)
        .padding(.bottom, designTokens.metrics.space.one)
    }

    /// The text field with a search glyph, grammar help and a clear button.
    @ViewBuilder
    var searchField: some View {
        #if DEBUG
        let _ = ClipListRenderProbe.noteSearchField()
        #endif
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.callout.weight(.medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            // Explicit prompt color: the system placeholder follows the window
            // appearance, not the theme, and vanishes when the two disagree.
            TextField(text: $store.query, selection: Bindable(searchFieldModel).selection,
                      prompt: Text("Search clips").foregroundStyle(.secondary)) {
                Text("Search clips")
            }
                .textFieldStyle(.plain)
                .foregroundStyle(.primary)
                .focused($focusTarget, equals: .search)
                .accessibilityLabel("Search clips")
                .accessibilityHint("Supports quotes, minus to exclude, and kind, app, in, before, after, on and size filters.")
                .onKeyPress(phases: [.down, .repeat]) { press in
                    handleKey(press, from: .search)
                }
            if PanelDisclosure.showsOperatorHints(focused: focusTarget == .search, query: store.query) {
                Text("kind:  app:  in:  before:  after:")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
                    .accessibilityHidden(true)
            } else if !store.query.isEmpty {
                IconButton("xmark.circle.fill", label: "Clear search", help: "Clear search") { store.query = "" }
            }
            IconButton("line.3.horizontal.decrease.circle", label: "Filters",
                       help: "Show or hide filters. " + SearchWarnings.grammarHint,
                       state: showsFilterRow ? .selected : .rest) { filtersExpanded.toggle() }
                .accessibilityValue(showsFilterRow ? "shown" : "hidden")
        }
        .help(SearchWarnings.grammarHint)
    }

    /// Whether the chip row is visible (searching, filtering or opened by the user).
    var showsFilterRow: Bool {
        let query = store.query
        // The filter parse only matters for an empty or blank query that the user did not open; any other
        // case already shows the row (see `PanelDisclosure.showsFilterRow`), so skip the parse on keystrokes.
        let needsFilterParse = !filtersExpanded && query.trimmingCharacters(in: .whitespaces).isEmpty
        let hasActiveFilters: Bool
        if needsFilterParse {
            hasActiveFilters = SearchExtrasMemo.shared.hasActiveFilters(query: query, categories: store.categories)
        } else {
            hasActiveFilters = false
        }
        return PanelDisclosure.showsFilterRow(query: query, hasActiveFilters: hasActiveFilters, userToggled: filtersExpanded)
    }

    /// Dismissible inline notice listing parser warnings for the current query.
    var searchNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Results that differ from the typed query are information; a filter the parser rejected is a warning.
            let isInfo = store.searchNotice != nil && searchWarnings.count == 1
            Image(systemName: isInfo ? "text.magnifyingglass" : BannerSeverity.warning.symbol)
                .foregroundStyle(isInfo ? tokens.textSecondary : designTokens.warning)
                .accessibilityHidden(true)
            Text(searchWarnings.joined(separator: ". "))
                .font(.caption)
                .foregroundStyle(tokens.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            IconButton("xmark", label: "Dismiss search notice", help: "Dismiss") { dismissedWarningQuery = store.query }
        }
        .accessibilityElement(children: .contain)
    }

    /// Parser warnings and the "showing results for" notice for the current query, empty once the user dismissed them
    /// for that exact query text. The parse is memoized per query text.
    var searchWarnings: [String] {
        guard dismissedWarningQuery != store.query else { return [] }
        let warnings = SearchExtrasMemo.shared.warnings(for: store.query, parse: { store.parsedQuery($0) })
        return warnings + [store.searchNotice].compactMap { $0 }
    }

    /// Distinct source-app names in loaded clips, for the app filter chip. Memoized per clips version.
    var knownAppNames: [String] {
        let clips = store.clips
        let stamp = SearchExtrasMemo.ClipsStamp(version: store.categoryPaneVersion, count: clips.count,
                                                firstID: clips.first?.id, lastID: clips.last?.id)
        return SearchExtrasMemo.shared.appNames(stamp: stamp, clips: clips)
    }
}
