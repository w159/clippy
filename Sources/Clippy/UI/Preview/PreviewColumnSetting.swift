import Foundation
import Observation

/// Observable mirror of `PreviewColumnPreferences.isEnabled`, read by `ClipListView`.
/// PERF: `@AppStorage` invalidated the whole panel body on every UserDefaults write (any key), even when the
/// column flag did not change. `isEnabled` is assigned only when the stored value differs, so observers
/// re-run only on a real change. Toggles that write through `PreviewColumnPreferences.setEnabled` still apply live.
@MainActor @Observable
final class PreviewColumnSetting {
    /// Shared instance over `UserDefaults.standard`.
    static let shared = PreviewColumnSetting()

    /// Whether the column is on. Written only by `refresh()`, and only on a real change.
    private(set) var isEnabled: Bool

    @ObservationIgnored private let defaults: UserDefaults
    /// Token kept to hold the observation for the lifetime of the model.
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    /// Reads the stored value and starts following changes to `defaults`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = PreviewColumnPreferences.isEnabled(defaults)
        // Delivered on the main queue, so the closure is main-actor isolated in fact.
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Re-reads the stored value; assigns (and so notifies observers) only when it differs.
    func refresh() {
        let stored = PreviewColumnPreferences.isEnabled(defaults)
        if stored != isEnabled { isEnabled = stored }
    }
}
