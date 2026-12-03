import Foundation
import Observation

/// What `ClipListView` holds that must not survive from one presentation to the next.
struct PanelResetSnapshot: Equatable {
    var showsHistory: Bool
    var paletteVisible: Bool
    var filtersExpanded: Bool
    var cursorIndex: Int
    var deletionPromptOpen: Bool
    var query: String
}

/// The panel keeps one SwiftUI tree alive across show/hide. This is its "a new presentation starts" signal:
/// `begin()` bumps an observed `generation`. The list resets itself when it sees a generation it has not applied,
/// both from `onChange(of: generation)` and from `onAppear` (a list re-attached after the lock view swap never
/// misses a bump, which a notification posted before its subscriptions came back could), and reports back what it reset.
@MainActor
@Observable
final class PanelPresentation {
    static let shared = PanelPresentation()

    /// Number of presentations begun. Observed: the list resets when this moves past what it last applied.
    private(set) var generation = 0
    /// True from `begin()` until `end()`. Observed: the list runs its event monitors only while this is true.
    private(set) var isShown = false
    /// Number of times a list reset itself for a presentation.
    @ObservationIgnored private(set) var resetCount = 0
    /// The state the list held just before and just after its last reset.
    @ObservationIgnored private(set) var lastReset: (before: PanelResetSnapshot, after: PanelResetSnapshot)?
    /// True while the panel shows the lock view; launch requests wait for the clip list instead of being consumed.
    @ObservationIgnored var lockShowing = false

    init() {}

    /// A new presentation is about to show: the list resets before its first frame.
    func begin() {
        generation &+= 1
        isShown = true
    }

    /// The panel was hidden: the list stops its event monitors until the next `begin()`.
    func end() {
        isShown = false
    }

    /// Called by the list at the end of its reset.
    func recordReset(before: PanelResetSnapshot, after: PanelResetSnapshot) {
        resetCount &+= 1
        lastReset = (before, after)
    }
}
