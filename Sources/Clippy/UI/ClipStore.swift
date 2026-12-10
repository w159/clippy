import Foundation
import GRDB
import Observation

#if canImport(AppKit)
    import AppKit
#endif

/// Lifecycle of the Smart Suggestions pane.
enum SuggestionsState: Equatable {
    case disabled, needsPermission, loading, ready, empty
}

/// View model for the panel: live observation of clips, categories, and
/// membership; FTS5 search when a query is typed. "Pinned" is derived:
/// a clip is pinned when it belongs to at least one category.
@MainActor
@Observable
final class ClipStore {
    var query: String = "" {
        didSet { scheduleRefilter() }
    }
    /// Widened from private(set): ClipStore+Older (paged history) appends to it.
    var clips: [Clip] = [] {
        // The category pane filters by the search hits held here (see clipsForCategory).
        didSet { categoryPaneVersion &+= 1 }
    }
    /// Clips loaded past the resident window by `loadOlder(before:limit:)`, newest
    /// first, appended to `clips` in browse mode. Dropped by `resetOlder()`.
    var olderClips: [Clip] = []
    /// False once `loadOlder` reached the oldest clip.
    var hasMoreOlder = true
    private(set) var categories: [Category] = []
    private(set) var membership: [Int64: Set<Int64>] = [:] {
        didSet { categoryPaneVersion &+= 1 }
    }
    /// Per-category ordered clip ID lists, keyed by categoryID.
    /// Reflects clip_category.sortOrder so category panes can present clips
    /// in user-defined order rather than global createdAt order.
    var categoryClipOrder: [Int64: [Int64]] = [:] {
        didSet { categoryPaneVersion &+= 1 }
    }
    /// Last search failure. Non-nil triggers an error banner with Retry in the
    /// panel. Cleared on the next successful search or when the query empties.
    var searchError: String?
    /// Trimmed query whose results are in `clips`. Lags `query` while a search
    /// is debounced or running; `hasPendingSearch` compares the two so Return
    /// pressed mid-typing can wait for the results it means instead of pasting
    /// the previous query's top clip.
    private(set) var completedQuery = "" {
        didSet { categoryPaneVersion &+= 1 }
    }
    /// Last DB observation failure. Non-nil triggers an error banner with a
    /// Retry that re-starts the ValueObservation pipelines.
    var observationError: String?
    /// Clip IDs with OCR (Extract Text) currently in flight. Lives on the store,
    /// not view state, because PanelController.show() builds a fresh ClipListView
    /// per presentation — view @State would drop both the spinner and the
    /// double-run guard if the panel is closed and reopened mid-recognition.
    ///
    /// OCR-05: this whole-store set still invalidates every observer on each OCR
    /// start/finish. New code should observe `ocrProgress(for:)` instead, which
    /// invalidates only the affected card; callers migrate off this set over time.
    var ocrInFlightClipIDs: Set<Int64> = []
    /// Per-clip OCR state, created on demand (see ClipStore+OCR.swift).
    @ObservationIgnored var ocrProgressByClip: [Int64: OCRProgress] = [:]
    /// Identity of the OCR run currently owning each clip; a completion whose
    /// token no longer matches was cancelled and must not write anything.
    @ObservationIgnored var ocrRunTokens: [Int64: UUID] = [:]
    /// Last category create/rename/delete failure (DAT-14) or failed background
    /// write (pin, delete, rename, filing; see `performWrite`). UI shows it as a
    /// banner and clears it.
    var categoryError: String?
    /// Last "load older" page failure. Loaded rows are kept; the list foot shows
    /// this with a Retry that calls `loadOlder` again. Cleared on the next success.
    var olderLoadError: String?
    /// Non-nil when the clip table is at or above 90% of the configured ceiling (DAT-06).
    private(set) var storageWarning: StorageUsage?

    /// Ranked Smart Suggestions for the current screen context (or a
    /// "Find Similar" clip). In memory only; dropped when the panel hides.
    var suggestions: [Suggestion] = []
    var suggestionsState: SuggestionsState = .disabled
    /// Human summary shown in the pane header. Never raw screen text.
    var suggestionsContextSummary: String?

    @ObservationIgnored var recents: [Clip] = [] {
        didSet {
            // The observation window is re-published for any write to clips (OCR
            // every ~2 s, each capture). An identical window changes nothing the
            // list or an active search shows, so it must not restart the search.
            guard recents != oldValue else { return }
            categoryPaneVersion &+= 1
            // Rebuilt once per observation pulse instead of once per
            // clipsForCategory call: the id lookup is hit several times per
            // redraw (sections, metadata, keyboard handling all query it).
            recentsByID = Dictionary(
                recents.compactMap { clip in clip.id.map { ($0, clip) } },
                uniquingKeysWith: { first, _ in first })
            refilterAfterPulse()
            pruneOlder()
        }
    }
    /// id -> clip lookup over `recents`, kept in sync by `recents.didSet`.
    @ObservationIgnored var recentsByID: [Int64: Clip] = [:]
    /// Decodes the observed window incrementally (see ClipWindowLoader).
    let windowLoader = ClipWindowLoader()
    @ObservationIgnored private var searchDebounce: Task<Void, Never>?
    /// The in-flight FTS read, cancelled whenever the query or window changes.
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// The one pending pulse-driven refilter (see `refilterAfterPulse`).
    @ObservationIgnored private var pulseRefilter: Task<Void, Never>?
    /// True from the moment a search is launched until it publishes or is invalidated.
    @ObservationIgnored private var searchInFlight = false
    /// A pulse arrived while the search for the current query was still running; run
    /// it once more when that one publishes instead of cancelling it.
    @ObservationIgnored private var searchRerunWanted = false
    /// Minimum spacing between pulse-driven searches while a query is active.
    @ObservationIgnored var pulseRefilterDelay: TimeInterval = 0.4
    /// Monotonic generation for the async FTS search. Incremented on every
    /// refilter that kicks off a background read; the completion discards
    /// results from any earlier generation so a fast-typed query or a DB pulse
    /// mid-search cannot overwrite the current results with stale ones.
    @ObservationIgnored var refilterToken = 0
    /// Where each semantic-merged hit came from (search pass 2); empty unless the semantic opt-in produced results.
    /// Deliberately ignored by observation: views read it together with `clips`, which is changed on any write.
    @ObservationIgnored var semanticMatches: [Int64: SearchMatchSource] = [:] {
        didSet { semanticMatchesAssignCount += 1 }
    }
    /// Test seam: how many times `semanticMatches` was assigned, so a pulse that clears and restores badges is visible.
    @ObservationIgnored private(set) var semanticMatchesAssignCount = 0
    /// Runs the keyword search off the main actor. A seam so tests can make it fail.
    typealias SearchRunner = @Sendable (ClipDatabase, String, Int) throws -> [Clip]
    @ObservationIgnored var searchRunner: SearchRunner = { database, query, limit in
        try database.searchClips(matching: query, limit: limit)
    }
    /// The query the shown results really answer when the typed one was misspelled and found nothing.
    private(set) var correctedQuery: String?
    /// What rows highlight: the query the results on screen match.
    var highlightQuery: String { correctedQuery ?? completedQuery }
    /// Says so when the results are not literal matches of what was typed.
    var searchNotice: String? {
        if let correctedQuery { return "No clips match \"\(completedQuery)\". Showing \"\(correctedQuery)\"" }
        if !completedQuery.isEmpty, fusedQuery == completedQuery, !clips.isEmpty {
            return "No clips contain \"\(completedQuery)\". Showing clips with a related meaning"
        }
        return nil
    }
    /// Gate and engine of the semantic pass; replaced in tests.
    @ObservationIgnored var semanticEnvironment = SemanticSearchEnvironment.standard
    /// The in-flight semantic merge; cancelled by every new search so overlapping
    /// runs do not each load and embed the candidate pool.
    @ObservationIgnored var semanticTask: Task<Void, Never>?
    /// Generation of the newest merge. A merge whose id is no longer current drops
    /// its result even if it finished before the cancel reached it.
    @ObservationIgnored var semanticRunID = 0
    /// Highest merge generation that finished (published or fell back).
    @ObservationIgnored var semanticCompletedRunID = 0
    /// Trimmed query whose fused (keyword plus semantic) order is on screen. While
    /// it matches the query being refreshed, a DB pulse keeps that order up
    /// instead of flashing the keyword-only one.
    @ObservationIgnored var fusedQuery: String?
    /// Bumped whenever the inputs of `clipsForCategory` change.
    @ObservationIgnored var categoryPaneVersion = 0
    /// Sidebar counts memo, rebuilt when categoryPaneVersion moves (see ClipStore+Categories.sidebarCountsSnapshot).
    @ObservationIgnored var sidebarCountsCache: SidebarCountsSnapshot?
    /// Filtered category-pane results for one query and data version.
    @ObservationIgnored var categoryPaneCache: (query: String, version: Int, results: [Int64: [Clip]])?
    /// The query last parsed for category-pane filtering, with when it was parsed
    /// (relative dates such as `#yesterday` move with the clock).
    @ObservationIgnored var localQueryParse: (query: String, parsed: ParsedQuery, at: Date)?
    /// How many times a category-pane query was parsed; observable in tests.
    @ObservationIgnored var localQueryParseCount = 0
    /// Generation for async suggestion ranking; stale completions are dropped.
    @ObservationIgnored var suggestionsToken = 0
    @ObservationIgnored private var clipsCancellable: AnyDatabaseCancellable?
    @ObservationIgnored private var categoriesCancellable: AnyDatabaseCancellable?
    let database: ClipDatabase
    let monitor: ClipboardMonitor?
    /// Pasteboard the OCR result is written to. Injectable for tests so
    /// the suppression test can use a scratch pasteboard instead of the
    /// real one (mirrors ClipboardMonitor's pasteboard seam).
    let pasteboard: NSPasteboard
    /// Text recognizer used by `extractText`; must call its completion on the
    /// main queue (as `OCRService.recognizeText` does). Injectable so tests can
    /// stub Vision, which is slow/flaky when cold on CI runners.
    let recognizer: (URL, @escaping @MainActor (OCRService.RecognitionResult) -> Void) -> Void
    let displayLimit = 300
    /// Serial lane for mutation writes. The shared DatabaseQueue serializes all
    /// access, so a synchronous write from the main thread stalls the UI while
    /// a capture write or iCloud export holds the queue (reads already moved
    /// off-main in refilter). One serial queue, not .global, so rapid mutations
    /// such as successive drag-reorders apply in the order they were issued.
    /// The GRDB ValueObservation republishes state after each write, so the UI
    /// never needs to wait on the write itself.
    private let writeQueue = DispatchQueue(
        label: "com.clippy.ClipStore.writes", qos: .userInitiated)

    /// - Parameters:
    ///   - database: shared clip database.
    ///   - monitor: clipboard monitor, when supplied, is used to suppress
    ///     re-capturing Clippy's own OCR pasteboard write.
    init(
        database: ClipDatabase,
        monitor: ClipboardMonitor? = nil,
        pasteboard: NSPasteboard = .general,
        recognizer: @escaping (URL, @escaping @MainActor (OCRService.RecognitionResult) -> Void) -> Void = {
            OCRService.recognizeText(in: $0, completion: $1)
        }
    ) {
        self.database = database
        self.monitor = monitor
        self.pasteboard = pasteboard
        self.recognizer = recognizer
        startObservations()
    }

    /// (Re)start both ValueObservation pipelines. Called once from init and again
    /// from retryObservation() when a prior pipeline failed and the user taps
    /// Retry. Cancels any existing cancellables first so it is idempotent.
    private func startObservations() {
        clipsCancellable?.cancel()
        categoriesCancellable?.cancel()
        let limit = displayLimit
        // Two observations on purpose: clips churn on every copy, while categories
        // and membership change rarely; separating them avoids refetching the clip
        // window for every category edit.
        // Recents window plus every categorized clip: categorized clips must
        // stay visible in their panes even when older than the window. The
        // loader decodes only rows that changed since the previous pulse.
        let loader = windowLoader
        let database = database
        let clipObservation = ValueObservation.tracking(
            // Explicit: a pulse with no changed rows reads only id and rowVersion,
            // and a region inferred from that read would be narrower than the window.
            region: Table("clips"), Table("clip_category"), Table("clip_version"),
            fetch: { db in try loader.load(db, limit: limit, generation: database.contentGeneration) }
        )
        // Identical windows (a write that touched nothing the list shows) are dropped
        // on the observation queue, not compared and republished on the main thread.
        .removeDuplicates()
        // Initial count + list fetch are deliberately scheduled away from the
        // main thread: opening the panel must not wait for SQLite. The first
        // observation is published as soon as it completes.
        clipsCancellable = clipObservation.start(
            in: database.dbQueue,
            scheduling: .async(onQueue: DispatchQueue.global(qos: .userInitiated)),
            onError: { [weak self] error in
                ClippyLog.error("Clip observation failed: \(error)", category: ClippyLog.storage)
                DispatchQueue.main.async { self?.observationError = error.localizedDescription }
            },
            onChange: { [weak self] window in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.observationError = nil
                    self.recents = window.clips
                    let usage = StorageUsage(count: window.total, ceiling: StorageCeiling.current)
                    let warning = usage.isNearCeiling ? usage : nil
                    if self.storageWarning != warning { self.storageWarning = warning }
                }
            }
        )

        let categoryObservation = ValueObservation.tracking {
            db -> ([Category], [Int64: Set<Int64>], [Int64: [Int64]]) in
            let categories = try Category.order(Column("sortOrder"), Column("createdAt")).fetchAll(
                db)
            let map = try ClipDatabase.buildMembershipMap(db)
            // Load per-category clip order from clip_category.sortOrder.
            let orderRows = try Row.fetchAll(
                db,
                sql: """
                    SELECT categoryID, clipID
                    FROM clip_category
                    ORDER BY categoryID ASC, sortOrder ASC, addedAt DESC
                    """
            )
            var order: [Int64: [Int64]] = [:]
            for row in orderRows {
                let catID: Int64 = row["categoryID"]
                let clipID: Int64 = row["clipID"]
                order[catID, default: []].append(clipID)
            }
            return (categories, map, order)
        }
        categoriesCancellable = categoryObservation.start(
            in: database.dbQueue,
            scheduling: .async(onQueue: .main),
            onError: { [weak self] error in
                ClippyLog.error(
                    "Category observation failed: \(error)", category: ClippyLog.storage)
                DispatchQueue.main.async { self?.observationError = error.localizedDescription }
            },
            onChange: { [weak self] categories, map, order in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.observationError = nil
                    self.categories = categories
                    self.membership = map
                    self.categoryClipOrder = order
                }
            }
        )
    }

    /// Re-run the search immediately. Bound to the Retry button on the search
    /// error banner; clears the error if the search now succeeds.
    func retrySearch() {
        refilter()
    }

    /// Tear down and re-start the DB observation pipelines. Bound to the Retry
    /// button on the observation error banner.
    func retryObservation() {
        observationError = nil
        startObservations()
    }

    // MARK: - Memory pressure

    /// Drop the in-memory clip array back to a small resident window so the OS
    /// can reclaim the Swift heap during a critical memory-pressure event. The
    /// DB is the source of truth; the GRDB observation will repopulate `recents`
    /// on the next write (which clears the pressure anyway). Safe to call from
    /// the main thread only.
    func trimResident() {
        // Keep only the 50 most-recent clips resident; categorized clips that
        // fall outside the window will reappear on the next DB observation pulse.
        let trimLimit = 50
        if recents.count > trimLimit {
            recents = Array(recents.prefix(trimLimit))
            ClippyLog.info(
                "trimResident: reduced resident clips to \(trimLimit)",
                category: ClippyLog.storage)
        }
    }

    // MARK: - Actions

    /// Shown when a background write fails.
    static let writeFailureMessage = "Couldn't save that change. Try again."

    /// Enqueue a DB mutation on the serial write lane. A failure is logged and
    /// published once on `categoryError`, which the panel shows as a banner.
    func performWrite(_ label: String, _ body: @escaping @Sendable () throws -> Void) {
        writeQueue.async { [weak self] in
            do {
                try body()
            } catch {
                ClippyLog.error("\(label) failed: \(error)", category: ClippyLog.storage)
                DispatchQueue.main.async { self?.reportWriteFailure() }
            }
        }
    }

    /// Like `performWrite`, but a failed write also runs `rollback` on the main actor, so an
    /// optimistic UI change does not outlive a write that never happened.
    func performWrite(
        _ label: String, rollback: @escaping @MainActor @Sendable () -> Void,
        _ body: @escaping @Sendable () throws -> Void
    ) {
        writeQueue.async { [weak self] in
            do {
                try body()
            } catch {
                ClippyLog.error("\(label) failed: \(error)", category: ClippyLog.storage)
                DispatchQueue.main.async {
                    rollback()
                    self?.reportWriteFailure()
                }
            }
        }
    }

    /// Publishes a write failure for the panel banner (the `categoryError` path).
    func reportWriteFailure(_ message: String = ClipStore.writeFailureMessage) {
        categoryError = message
    }

    /// Pin / Unpin (Cmd+P, menu, card). Pinned means filed in any category (see `isPinned`), so
    /// the action uses that same definition: a pinned clip leaves every category, an unpinned one
    /// joins the starter category. (It used to toggle only the starter, so the label never flipped.)
    func togglePin(_ clip: Clip) {
        guard let id = clip.id else { return }
        performWrite("togglePin") { [database] in
            try database.togglePinned(clipID: id)
        }
    }

    func setClip(_ clip: Clip, inCategory categoryID: Int64, _ isMember: Bool) {
        guard let id = clip.id else { return }
        performWrite("setClip") { [database] in
            try database.setClip(id, inCategory: categoryID, isMember)
        }
    }

    func addClip(id clipID: Int64, toCategory categoryID: Int64) {
        performWrite("addClip") { [database] in
            try database.setClip(clipID, inCategory: categoryID, true)
        }
    }

    /// Files a clip into `categoryID`, honoring the single-vs-multiple setting.
    /// When multiple categories are disallowed (default), the clip is first
    /// removed from every other category so it lives in exactly one.
    func fileClip(id clipID: Int64, intoCategory categoryID: Int64) {
        // Snapshot the memberships on the main thread (`membership` is
        // observed), then run removals + add as one enqueued unit so another
        // mutation cannot interleave between them.
        let others =
            AppSettings.shared.allowMultipleCategories
            ? []
            : (membership[clipID] ?? []).subtracting([categoryID])
        performWrite("fileClip") { [database] in
            try database.fileClip(clipID, into: categoryID, leaving: others)
        }
    }

    func delete(_ clip: Clip) {
        guard let id = clip.id else { return }
        if olderClips.contains(where: { $0.id == id }) {
            olderClips.removeAll { $0.id == id }
            refilter()
        }
        performWrite("deleteClip") { [database] in
            try database.deleteClip(id: id)
            ClipSpotlightIndexer.remove(clipID: id)
        }
    }

    /// Debounced entry from `query.didSet`. An empty query refilters
    /// immediately (so clearing search feels instant); a non-empty query waits
    /// ~180ms for the user to stop typing, coalescing rapid keystrokes into one
    /// FTS5 read instead of one per character on the main thread.
    private func scheduleRefilter() {
        // Every keystroke invalidates whatever search is running or pending, so a
        // late result for the previous query can never land (KEY-02).
        invalidateSearch()
        pulseRefilter?.cancel()
        pulseRefilter = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchDebounce?.cancel()
        if trimmed.isEmpty {
            // Immediate: clearing search should never feel laggy.
            searchError = nil
            semanticMatches = [:]
            fusedQuery = nil
            setCorrectedQuery(nil)
            showResidentClips()
            // Only on change: the assignment notifies every reader of `completedQuery` and bumps `categoryPaneVersion`.
            if !completedQuery.isEmpty { completedQuery = "" }
            return
        }
        searchDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self else { return }
            // refilter touches observed state; route it through the main
            // thread so SwiftUI observes the change on the right queue.
            await MainActor.run { self.refilter() }
        }
    }

    /// True while `clips` still holds results for an older query.
    var hasPendingSearch: Bool {
        completedQuery != query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Skips the debounce: runs the search for the current query now. Used when
    /// the user commits (Return) before the debounce fired.
    func searchNow() {
        guard hasPendingSearch else { return }
        searchDebounce?.cancel()
        refilter()
    }

    /// While a query is active, a changed window (each capture, each OCR write) re-runs
    /// the search, but never more than once per `pulseRefilterDelay`: pulses inside the
    /// window share one trailing run that reads the newest window, so a newly captured
    /// matching clip still lands. Browsing has nothing to search and refilters at once.
    private func refilterAfterPulse() {
        guard HistoryPanePolicy.isSearching(query) else {
            pulseRefilter?.cancel()
            pulseRefilter = nil
            refilter()
            return
        }
        guard pulseRefilter == nil else { return }
        let delay = pulseRefilterDelay
        pulseRefilter = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pulseRefilter = nil
            // A search for this very query is still running: let it finish and
            // publish (under steady capture/OCR churn a search slower than the
            // pulse window would otherwise be cancelled every time and never land),
            // then run once more over the newer window. A query change still
            // cancels at once (`invalidateSearch`).
            if self.searchInFlight { self.searchRerunWanted = true } else { self.refilter() }
        }
    }

    /// Bump the generation and cancel the running search. Called on EVERY path
    /// (empty query included) so no earlier completion can overwrite the list.
    private func invalidateSearch() {
        refilterToken &+= 1
        searchTask?.cancel()
        searchTask = nil
        searchInFlight = false
        searchRerunWanted = false
        semanticTask?.cancel()
        semanticTask = nil
    }

    private func refilter() {
        invalidateSearch()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            searchError = nil
            semanticMatches = [:]
            fusedQuery = nil
            setCorrectedQuery(nil)
            showResidentClips()
            // Only on change: the assignment notifies every reader of `completedQuery` and bumps `categoryPaneVersion`.
            if !completedQuery.isEmpty { completedQuery = "" }
            return
        }
        let token = refilterToken
        let database = self.database
        let limit = displayLimit
        let run = searchRunner
        // A cancellable task keyed by the generation: cancelled before the read
        // starts or before publishing, it does nothing.
        searchInFlight = true
        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let outcome: Result<(clips: [Clip], corrected: String?), Error>
            do {
                var found = try run(database, trimmed, limit)
                var corrected: String?
                if found.isEmpty, !Task.isCancelled, let better = try database.correctedQuery(for: trimmed) {
                    found = try run(database, better, limit)
                    if !found.isEmpty { corrected = better }
                }
                outcome = .success((found, corrected))
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.refilterToken == token else { return }
                switch outcome {
                case .success(let found):
                    self.searchError = nil
                    self.setCorrectedQuery(found.corrected)
                    self.completedQuery = trimmed
                    self.publishKeywordResults(found.clips, query: trimmed, token: token)
                case .failure(let error):
                    ClippyLog.error("Search failed: \(error)", category: ClippyLog.storage)
                    // The banner carries the failure and a Retry action. The list is
                    // emptied because `completedQuery` now names this query: leaving
                    // the previous query's results would let Return paste its top clip.
                    self.searchError = error.localizedDescription
                    self.fusedQuery = nil
                    self.setCorrectedQuery(nil)
                    self.publishResults([], matches: [:])
                    self.completedQuery = trimmed
                }
                self.searchInFlight = false
                if self.searchRerunWanted {
                    self.searchRerunWanted = false
                    self.refilter()
                }
            }
        }
    }

    /// Assigned only on change: every row reads it through `highlightQuery`.
    private func setCorrectedQuery(_ value: String?) {
        if correctedQuery != value { correctedQuery = value }
    }

    /// Shows the keyword hits. Only when there are none may the semantic pass offer related clips. When those
    /// are already on screen for this very query (a DB pulse refreshing the search), they stay until the new
    /// ones are ready, so the list does not flash empty or lose the cursor's anchor in between.
    private func publishKeywordResults(_ found: [Clip], query trimmed: String, token: Int) {
        let semantic = found.isEmpty && SemanticSearchGate.shouldRun(query: trimmed, optedIn: semanticEnvironment.isEnabled())
        if !(semantic && fusedQuery == trimmed) {
            fusedQuery = nil
            publishResults(found, matches: [:])
        }
        if semantic { scheduleSemanticMerge(query: trimmed, token: token, keyword: found) }
    }

    /// Assigns only what changed, so an identical refresh invalidates no view.
    func publishResults(_ newClips: [Clip], matches: [Int64: SearchMatchSource]) {
        if Self.differs(clips, newClips) { clips = newClips }
        if semanticMatches != matches { semanticMatches = matches }
    }

    /// Browse mode: the resident window, assigned only when it differs from what is shown
    /// (opening the panel clears the query and found the same 300 clips every time).
    private func showResidentClips() {
        let resident = residentClips()
        if Self.differs(clips, resident) { clips = resident }
    }

    /// Cheap inequality: a different count or id order decides at once (the usual case for a
    /// new query), and the field-by-field compare only runs for lists that kept the same ids.
    private static func differs(_ old: [Clip], _ new: [Clip]) -> Bool {
        guard old.count == new.count else { return true }
        for index in old.indices where old[index].id != new[index].id { return true }
        return old != new
    }
}

extension Clip {
    /// In-memory match used to scope the search field to the active category
    /// pane (the database search runs against the whole history). Understands
    /// the same grammar as ClipDatabase.search except `in:` (the pane already
    /// scopes the category), and matches free text the same way: anywhere in
    /// the text, title, OCR text, source app name or file path,
    /// case- and diacritic-insensitive. `app:` still restricts to an app, and a
    /// plain `#word` is text-or-app.
    func matchesLocally(query: String) -> Bool {
        matchesLocally(ClipQueryParser.parse(query))
    }

    /// Same match for an already parsed query, so a pane filtering many clips
    /// parses once.
    func matchesLocally(_ parsed: ParsedQuery) -> Bool {
        if !parsed.kinds.isEmpty, !parsed.kinds.contains(where: { $0.matches(self) }) { return false }
        if parsed.excludedKinds.contains(where: { $0.matches(self) }) { return false }
        let name = sourceAppName?.lowercased() ?? ""
        let bundle = sourceAppBundleID?.lowercased() ?? ""
        let haystacks = freeTextHaystacks
        func has(_ needle: String) -> Bool { haystacks.contains { SearchHighlight.contains($0, needle) } }
        func isApp(_ app: String) -> Bool { name.contains(app) || bundle.contains(app) }
        if !parsed.sourceApps.isEmpty {
            let exact = parsed.exactSourceApps
            let matched = exact.contains(where: isApp)
                || parsed.hashTerms.contains(where: { has("#" + $0) || isApp($0) })
            if !matched { return false }
        }
        if parsed.exactExcludedApps.contains(where: isApp) { return false }
        if parsed.excludedHashTerms.contains(where: { has("#" + $0) || isApp($0) }) { return false }
        if let since = parsed.since, createdAt < since { return false }
        if let until = parsed.until, createdAt >= until { return false }
        if !parsed.sizeConstraints.isEmpty {
            let size = byteSize ?? contentText.utf8.count
            if !parsed.sizeConstraints.allSatisfy({ $0.matches(size) }) { return false }
        }

        if parsed.excludedTerms.contains(where: has) || parsed.excludedPhrases.contains(where: has) { return false }
        return parsed.highlightTerms.allSatisfy(has)
    }
}
