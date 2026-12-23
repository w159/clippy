import Foundation

/// Decides once per Mac which "Show Clippy" shortcut applies when the user has not recorded one.
///
/// Up to 3.0 the default was Shift-Command-V, and it was never written to disk: a user who kept it has
/// no stored chord. Changing `HotKeyAction.defaultChord` alone would therefore move their shortcut on
/// update. `settle` runs before the first shortcut is registered and writes the old chord down for a Mac
/// that already ran Clippy, so only a new install gets the new default.
enum PanelShortcutDefault {
    /// Set once the decision is made. Without it, the second launch of a new install would look like an
    /// update, and Reset would be undone at the next launch. Not part of any settings reset or export.
    static let settledKey = "hotkey.panelDefaultSettled"

    /// What `settle` did.
    enum Outcome: String {
        /// Decided at an earlier launch.
        case alreadySettled
        /// No trace of an earlier Clippy: the new default applies.
        case newInstall
        /// Updated with the old default in use: it is now stored as the user's own chord.
        case keptOldDefault
        /// Updated with a recorded chord, or with the shortcut turned off: nothing changed.
        case keptUserChoice
    }

    /// Runs the decision. Call before the database opens, because opening it creates the file that
    /// tells an update from a new install.
    @discardableResult
    static func settle(defaults: UserDefaults = .standard,
                       domainName: String = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName,
                       databaseExists: Bool = FileManager.default.fileExists(atPath: standardDatabasePath)) -> Outcome {
        guard !defaults.bool(forKey: settledKey) else { return .alreadySettled }
        // The marker goes last: if Clippy is killed between the writes, the next launch decides again.
        defer { defaults.set(true, forKey: settledKey) }
        let action = HotKeyAction.showPanel
        if defaults.bool(forKey: action.disabledKey) || HotKeyChord.decode(defaults.data(forKey: action.defaultsKey)) != nil {
            return .keptUserChoice
        }
        guard databaseExists || hasStoredSettings(defaults, domainName: domainName) else { return .newInstall }
        defaults.set(HotKeyChord.oldPanelDefault.encoded(), forKey: action.defaultsKey)
        return .keptOldDefault
    }

    /// Whether an earlier Clippy saved anything. Reads the app's own domain, because `object(forKey:)`
    /// also returns registered defaults, which exist on a new install too.
    private static func hasStoredSettings(_ defaults: UserDefaults, domainName: String) -> Bool {
        guard let stored = defaults.persistentDomain(forName: domainName) else { return false }
        return stored[OnboardingModel.completedVersionKey] != nil
            || AppSettings.Keys.allPersisted.contains { stored[$0] != nil }
    }

    /// Where every Clippy version keeps its history (see `ClipDatabase.init`).
    private static var standardDatabasePath: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clippy/clippy.sqlite").path
    }
}
