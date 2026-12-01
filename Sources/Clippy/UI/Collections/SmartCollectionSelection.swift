import Foundation
import Observation

/// Data access used by the selection model; injectable for tests.
protocol SmartCollectionSource {
    /// All collections in sort order.
    func collections() throws -> [SmartCollection]
    /// Number of clips matching the rule (capped by `limit`).
    func count(matching rule: SmartCollectionRule, limit: Int) throws -> Int
    /// Clips matching the rule, newest first.
    func clips(matching rule: SmartCollectionRule, limit: Int) throws -> [Clip]
    /// The clips among `ids` that match the rule, however many other clips match it.
    func clips(matching rule: SmartCollectionRule, among ids: [Int64]) throws -> [Clip]
    /// Deletes the collection rule only.
    func delete(id: Int64) throws
}

extension SmartCollectionSource {
    /// Fallback for sources without a direct membership query: the whole rule set, filtered.
    func clips(matching rule: SmartCollectionRule, among ids: [Int64]) throws -> [Clip] {
        let wanted = Set(ids)
        return try clips(matching: rule, limit: Int.max).filter { $0.id.map(wanted.contains) ?? false }
    }
}

/// `ClipDatabase`-backed source. Sensitive clips are excluded from counts and results by the caller's rule evaluation
/// using the shared flag store.
struct DatabaseSmartCollectionSource: SmartCollectionSource {
    let database: ClipDatabase

    /// All collections.
    func collections() throws -> [SmartCollection] { try database.smartCollections() }

    /// Counts matches; sensitive clips are filtered out of the number.
    func count(matching rule: SmartCollectionRule, limit: Int) throws -> Int {
        try clips(matching: rule, limit: limit).count
    }

    /// Matches with sensitive clips removed (they never appear in derived lists).
    func clips(matching rule: SmartCollectionRule, limit: Int) throws -> [Clip] {
        try database.clips(matching: rule, limit: limit, sensitiveStore: SensitiveFlagStore.current)
            .filter { !SensitiveContent.isSensitive(clip: $0) }
    }

    /// Members among `ids` (sensitive clips removed), found by id so a rule with more
    /// matches than any list cap still reports every searched clip that belongs.
    func clips(matching rule: SmartCollectionRule, among ids: [Int64]) throws -> [Clip] {
        try database.clips(matching: rule, limit: Swift.max(ids.count, 1), sensitiveStore: SensitiveFlagStore.current,
                           amongIDs: ids)
            .filter { !SensitiveContent.isSensitive(clip: $0) }
    }

    /// Deletes the rule.
    func delete(id: Int64) throws { try database.deleteSmartCollection(id: id) }
}

/// Selection + counts for the sidebar's smart collections. The History list filters by `activeRule`
/// (evaluate it with `ClipDatabase.clips(matching:)` or call `selectedClips()`), nil meaning no smart filter.
@MainActor
@Observable
final class SmartCollectionSelection {
    /// Highest count displayed; larger sets show as `countCap+`.
    static let countCap = 999

    /// Loaded collections.
    private(set) var collections: [SmartCollection] = []
    /// Clip counts by collection id.
    private(set) var counts: [Int64: Int] = [:]
    /// Selected collection id, nil when no smart collection filters History.
    private(set) var selectedID: Int64?
    /// Last error message (never contains clip content).
    private(set) var errorText: String?

    private let source: SmartCollectionSource

    /// Creates the model on a source.
    init(source: SmartCollectionSource) { self.source = source }

    /// Default model on the shared database.
    convenience init() { self.init(source: DatabaseSmartCollectionSource(database: ClipDatabase.shared)) }

    /// The selected collection.
    var selected: SmartCollection? { collections.first { $0.id == selectedID } }

    /// Rule the History filter should apply, nil when nothing is selected.
    var activeRule: SmartCollectionRule? { selected?.rule }

    /// Reloads collections and counts; drops a selection whose collection disappeared.
    func reload() {
        do {
            collections = try source.collections()
            counts = Dictionary(uniqueKeysWithValues: collections.compactMap { collection in
                collection.id.map { ($0, (try? source.count(matching: collection.rule, limit: Self.countCap + 1)) ?? 0) }
            })
            if let selectedID, !collections.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
            errorText = nil
        } catch {
            errorText = "Could not load smart collections."
        }
    }

    /// Selects a collection; selecting the selected one again clears the filter.
    func toggle(_ id: Int64) { selectedID = selectedID == id ? nil : id }

    /// Clears the smart filter.
    func clear() { selectedID = nil }

    /// Display text for a count, e.g. `12` or `999+`.
    func countLabel(for id: Int64) -> String {
        let value = counts[id] ?? 0
        return value > Self.countCap ? "\(Self.countCap)+" : "\(value)"
    }

    /// Clips of the selected collection (empty when none selected).
    func selectedClips(limit: Int = 300) -> [Clip] {
        guard let rule = activeRule else { return [] }
        return (try? source.clips(matching: rule, limit: limit)) ?? []
    }

    /// Ids among `ids` that belong to the selected collection (all of them when none is
    /// selected). Used to apply the rule to search hits without the list cap.
    func members(among ids: [Int64]) -> Set<Int64> {
        guard let rule = activeRule else { return Set(ids) }
        return Set(((try? source.clips(matching: rule, among: ids)) ?? []).compactMap(\.id))
    }

    /// Deletes a collection rule and refreshes.
    func delete(_ id: Int64) {
        do { try source.delete(id: id) } catch { errorText = "Could not delete the collection." }
        if selectedID == id { selectedID = nil }
        reload()
    }
}
