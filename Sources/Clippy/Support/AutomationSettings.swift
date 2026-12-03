import Foundation

/// UserDefaults-backed switches for the automation surface (URL scheme, Spotlight,
/// CLI). Kept out of `AppSettings` on purpose; every key is prefixed `automation.`.
///
/// Keys:
/// - `automation.urlSchemeWrites` (Bool, default false): `clippy://add` and
///   `clippy://paste-latest` run without a prompt.
/// - `automation.spotlightIndexing` (Bool, default false): donate non-sensitive
///   clip titles/previews to Spotlight. Text leaves Clippy for the system index,
///   so this is explicit opt-in.
struct AutomationSettings {
    static let urlSchemeWritesKey = "automation.urlSchemeWrites"
    static let spotlightIndexingKey = "automation.spotlightIndexing"

    private let defaults: UserDefaults

    /// `defaults` is injectable so tests never touch the real domain.
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Whether mutating URL actions skip the once-per-session prompt.
    var allowURLSchemeWrites: Bool {
        get { defaults.bool(forKey: Self.urlSchemeWritesKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.urlSchemeWritesKey) }
    }

    /// Whether clips are donated to Spotlight (default off).
    var spotlightIndexingEnabled: Bool {
        get { defaults.bool(forKey: Self.spotlightIndexingKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.spotlightIndexingKey) }
    }
}
