import Foundation
import Observation

/// Selection flags of one row. A row reads only its own instance in `body`, so a cursor move
/// invalidates exactly the rows whose flag flipped (the old and the new cursor row).
@MainActor @Observable
final class RowSelectionFlags {
    /// Drawn as selected: in the multi-selection, or the cursor row when there is none.
    var isSelected: Bool
    /// The keyboard cursor row.
    var isCursor: Bool
    /// The pointer is over the row (gates the row's context menu content).
    var isHovered: Bool

    init(isSelected: Bool = false, isCursor: Bool = false, isHovered: Bool = false) {
        self.isSelected = isSelected
        self.isCursor = isCursor
        self.isHovered = isHovered
    }
}

/// The clip list cursor and multi-selection, held outside the SwiftUI `@State` of `ClipListView` so a
/// cursor move does not re-run the parent `body` or the list builder.
///
/// Observed (read only by the small host views in `ClipCursorHosts`, never by `ClipListView.body` or the
/// list builder): `cursorID`, `cursorClip`, `inspectedClip`, `multiCount`, `quickPasteVisible`, and the per-row flags.
/// Everything else is `@ObservationIgnored`: key handlers read it at event time.
@MainActor @Observable
final class ClipCursorModel {
    /// Id of the clip under the cursor; nil when the list is empty.
    private(set) var cursorID: Int64?
    /// The clip under the cursor.
    private(set) var cursorClip: Clip?
    /// The clip the inspector shows: the cursor clip, except while an arrow key is held down (see `inspect`).
    private(set) var inspectedClip: Clip?
    /// Size of the published multi-selection (0 when none); the batch bar and footer follow it.
    private(set) var multiCount = 0
    /// True while Cmd+Option is held: shows the quick-paste digit badges (FEAT-03).
    private(set) var quickPasteVisible = false
    /// Auto-file suggestion held for `autoFileClipID` (the tray follows it). Lives here, not in the panel's
    /// `@State`, so a cursor move onto a row with a suggestion does not re-run `ClipListView.body`.
    private(set) var autoFileClipID: Int64?
    private(set) var autoFileItems: [AutoFileTrayItem] = []

    /// Row index of the cursor in the visible clips.
    @ObservationIgnored private(set) var cursorIndex = 0
    /// Explicit multi-selection by clip ID (empty: the cursor row alone is the active clip).
    @ObservationIgnored private(set) var published: Set<Int64> = []
    /// Anchor + cursor selection model (KEY-04); republished into `published`.
    @ObservationIgnored var rangeModel = RangeSelectionModel()
    /// The keyboard-anchored clip, tracked across DB pulses so a capture does not yank the highlight.
    @ObservationIgnored var anchoredClipID: Int64?
    /// Column remembered across consecutive Up/Down moves (KEY-03).
    @ObservationIgnored var navColumn: Int?
    /// True from a query edit until the user moves the cursor: new results select their top match.
    @ObservationIgnored var selectionFollowsTop = false
    /// The card under the pointer, used to resolve right-click selection (KEY-07).
    @ObservationIgnored private(set) var hoveredClipID: Int64?

    /// Ids drawn as selected, and the cursor id, as last written to `flags`.
    @ObservationIgnored private var effective: Set<Int64> = []
    @ObservationIgnored private var flaggedCursorID: Int64?
    @ObservationIgnored private var flags: [Int64: RowSelectionFlags] = [:]

    /// Content key of the suggestion in the tray (read only when it is dismissed).
    @ObservationIgnored private(set) var autoFileContentKey = ""

    /// Test seam: how many flag values were written (a plain move writes 2).
    @ObservationIgnored private(set) var flagWrites = 0

    init() {}

    /// The flags a row reads. Created on first use from the current state and kept for the model's
    /// lifetime, so a live row and later flag updates always share one instance.
    func rowState(for id: Int64) -> RowSelectionFlags {
        if let existing = flags[id] { return existing }
        let created = RowSelectionFlags(
            isSelected: effective.contains(id), isCursor: id == flaggedCursorID, isHovered: id == hoveredClipID)
        flags[id] = created
        return created
    }

    /// Single write path for the cursor and the multi-selection. `clips` is the pane's visible clips and
    /// `index` the new cursor row in it. Writes only the observed values and flags that changed (two flags
    /// on a plain move). `updateAnchor` follows the cursor clip so a DB pulse re-indexes onto it.
    func commit(index: Int, clips: [Clip], published newPublished: Set<Int64>, updateAnchor: Bool = true) {
        let clip = clips.indices.contains(index) ? clips[index] : nil
        cursorIndex = index
        if published != newPublished { published = newPublished }
        if multiCount != newPublished.count { multiCount = newPublished.count }
        let id = clip?.id
        if cursorID != id { cursorID = id }
        if cursorClip != clip { cursorClip = clip }
        inspect(clip)
        if updateAnchor, let id, anchoredClipID != id { anchoredClipID = id }
        applyFlags(selected: newPublished.isEmpty ? (id.map { [$0] } ?? []) : newPublished, cursor: id)
    }

    // MARK: - Inspector pacing

    /// Shortest time between two clips in the inspector. macOS repeats a held key every 90 ms by default and every
    /// 30 ms at its fastest, so separate presses and the default repeat show every clip at once, and only a faster
    /// repeat skips some.
    static let inspectorInterval: Duration = .milliseconds(80)

    @ObservationIgnored private var lastInspection: ContinuousClock.Instant?
    @ObservationIgnored private var pendingInspection: Task<Void, Never>?

    /// Shows `clip` in the inspector: now, or, when the last change is less than `inspectorInterval` old, when that
    /// time is up, and then for whatever clip the cursor is on. Laying out the inspector is a large part of an arrow
    /// press, and a clip the cursor has already left is not worth that. `now` is a test seam.
    func inspect(_ clip: Clip?, now: ContinuousClock.Instant = .now) {
        let due = lastInspection.map { $0 + Self.inspectorInterval } ?? now
        // The clip already on show (edited, or the cursor came back to it) and an empty list never wait.
        guard now < due, let clip, clip.id != inspectedClip?.id else {
            pendingInspection?.cancel()
            pendingInspection = nil
            if inspectedClip?.id != clip?.id { lastInspection = now }
            if inspectedClip != clip { inspectedClip = clip }
            return
        }
        guard pendingInspection == nil else { return }
        pendingInspection = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            pendingInspection = nil
            inspect(cursorClip)
        }
    }

    /// Replaces the multi-selection, leaving the cursor row and the anchor where they are.
    func updatePublished(_ ids: Set<Int64>, clips: [Clip]) {
        commit(index: cursorIndex, clips: clips, published: ids, updateAnchor: false)
    }

    /// Forgets the cursor, the selection and the anchor (new suggestions, pane reset before the new clips land).
    func reset() {
        cursorIndex = 0
        if !published.isEmpty { published = [] }
        if multiCount != 0 { multiCount = 0 }
        if cursorID != nil { cursorID = nil }
        if cursorClip != nil { cursorClip = nil }
        inspect(nil)
        anchoredClipID = nil
        applyFlags(selected: [], cursor: nil)
        setAutoFile(clipID: nil, items: [])
    }

    /// Shows `items` in the auto-file tray for `clipID`. Writes only values that differ.
    func setAutoFile(clipID: Int64?, items: [AutoFileTrayItem], contentKey: String? = nil) {
        if let contentKey, autoFileContentKey != contentKey { autoFileContentKey = contentKey }
        if autoFileItems != items { autoFileItems = items }
        if autoFileClipID != clipID { autoFileClipID = clipID }
    }

    /// Hides the tray's items (accepted or dismissed), keeping the clip id.
    func clearAutoFileItems() {
        if !autoFileItems.isEmpty { autoFileItems = [] }
    }

    /// Drops the flags of rows that left the list (`ids` is the pane's current ids); the cursor and hover
    /// rows keep theirs. A live row that is not in `ids` is leaving, and a later row rebuilds its flags.
    func prune(keeping ids: Set<Int64>) {
        flags = flags.filter { ids.contains($0.key) || $0.key == flaggedCursorID || $0.key == hoveredClipID }
    }

    /// Test seam: number of rows holding flags.
    var flagCount: Int { flags.count }

    /// Cmd+Option held or released.
    func setQuickPasteVisible(_ visible: Bool) {
        if quickPasteVisible != visible { quickPasteVisible = visible }
    }

    /// The pointer entered (`inside`) or left the row of `id`.
    func hoverChanged(id: Int64?, inside: Bool) {
        if inside {
            setHovered(id)
        } else if hoveredClipID == id {
            setHovered(nil)
        }
    }

    private func setHovered(_ id: Int64?) {
        guard hoveredClipID != id else { return }
        if let old = hoveredClipID, let flag = flags[old], flag.isHovered {
            flag.isHovered = false
            flagWrites += 1
        }
        hoveredClipID = id
        if let id {
            let flag = rowState(for: id)
            if !flag.isHovered {
                flag.isHovered = true
                flagWrites += 1
            }
        }
    }

    /// Writes `isSelected` for ids whose membership changed and `isCursor` for the old and new cursor row.
    private func applyFlags(selected newEffective: Set<Int64>, cursor id: Int64?) {
        if newEffective != effective {
            for changed in effective.symmetricDifference(newEffective) {
                guard let flag = flags[changed] else { continue }
                let value = newEffective.contains(changed)
                if flag.isSelected != value {
                    flag.isSelected = value
                    flagWrites += 1
                }
            }
            effective = newEffective
        }
        if flaggedCursorID != id {
            if let old = flaggedCursorID, let flag = flags[old], flag.isCursor {
                flag.isCursor = false
                flagWrites += 1
            }
            flaggedCursorID = id
            if let id, let flag = flags[id], !flag.isCursor {
                flag.isCursor = true
                flagWrites += 1
            }
        }
    }
}
