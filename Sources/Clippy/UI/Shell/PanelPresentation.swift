import Foundation

extension Notification.Name {
    /// Posted by `PanelController` on every show of the reused clip list. `ClipListView` resets the
    /// state a freshly built view used to start with (pane, cursor, overlays, focus, scroll).
    static let clippyPanelPresentationBegan = Notification.Name("clippy.panel.presentationBegan")
}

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
/// `begin()` posts the notification the list resets on, and the list reports back what it reset.
@MainActor
final class PanelPresentation {
    static let shared = PanelPresentation()

    /// Number of presentations begun.
    private(set) var generation = 0
    /// Number of times a list reset itself for a presentation.
    private(set) var resetCount = 0
    /// The state the list held just before and just after its last reset.
    private(set) var lastReset: (before: PanelResetSnapshot, after: PanelResetSnapshot)?

    init() {}

    /// A new presentation is about to show: tell the list to reset (synchronously, before the first frame).
    func begin(center: NotificationCenter = .default) {
        generation &+= 1
        center.post(name: .clippyPanelPresentationBegan, object: nil)
    }

    /// Called by the list at the end of its reset.
    func recordReset(before: PanelResetSnapshot, after: PanelResetSnapshot) {
        resetCount &+= 1
        lastReset = (before, after)
    }
}
