import Carbon.HIToolbox
import XCTest
@testable import Clippy

/// The "Show Clippy" default changed after 3.0. New installs get the new one; an update must never move
/// the shortcut of someone who already uses Clippy, including someone who never recorded one.
@MainActor
final class PanelShortcutDefaultTests: XCTestCase {
    private var defaults: UserDefaults!
    private var domain = ""

    private let oldDefault = HotKeyChord(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey))
    private let newDefault = HotKeyChord(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey | controlKey))
    private let custom = HotKeyChord(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | optionKey))
    private let action = HotKeyAction.showPanel

    override func setUp() async throws {
        domain = "clippy.shortcut.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: domain)
        defaults = nil
    }

    private func settle(databaseExists: Bool) -> PanelShortcutDefault.Outcome {
        PanelShortcutDefault.settle(defaults: defaults, domainName: domain, databaseExists: databaseExists)
    }

    /// What a launch would register, read by a new center as after a restart.
    private var chordAtLaunch: HotKeyChord? { HotKeyCenter(defaults: defaults).storedChord(for: action) }

    // MARK: New install

    func testNewInstallGetsTheNewDefaultAndKeepsItOnLaterLaunches() {
        XCTAssertEqual(settle(databaseExists: false), .newInstall)
        XCTAssertEqual(chordAtLaunch, newDefault)
        XCTAssertNil(defaults.data(forKey: action.defaultsKey), "a default is not written down as a user's choice")

        // The first launch created the database and finished the tour; the second must not read that as an update.
        OnboardingModel.markCompleted(defaults: defaults)
        XCTAssertEqual(settle(databaseExists: true), .alreadySettled)
        XCTAssertEqual(chordAtLaunch, newDefault)
    }

    func testRegisteredDefaultsDoNotMakeANewInstallLookLikeAnUpdate() {
        AppSettings.registerDefaults(defaults)
        XCTAssertNotNil(defaults.object(forKey: AppSettings.Keys.themePreset), "registered defaults are visible here")
        XCTAssertEqual(settle(databaseExists: false), .newInstall)
    }

    // MARK: Update

    func testUpdateKeepsTheOldDefaultOfSomeoneWhoNeverChangedIt() {
        OnboardingModel.markCompleted(defaults: defaults)
        XCTAssertNil(defaults.data(forKey: action.defaultsKey), "3.0 never stored its default")
        XCTAssertEqual(settle(databaseExists: true), .keptOldDefault)
        XCTAssertEqual(chordAtLaunch, oldDefault)
        XCTAssertEqual(settle(databaseExists: true), .alreadySettled)
        XCTAssertEqual(chordAtLaunch, oldDefault)
    }

    func testEitherAHistoryOrAStoredSettingCountsAsAnUpdate() {
        // Tour never finished and no setting touched: only the database shows it.
        XCTAssertEqual(settle(databaseExists: true), .keptOldDefault)
        XCTAssertEqual(chordAtLaunch, oldDefault)

        // History file removed: the finished tour, or any stored setting, still shows it.
        for key in [OnboardingModel.completedVersionKey, AppSettings.Keys.maxHistoryItems] {
            defaults.removePersistentDomain(forName: domain)
            defaults.set(1, forKey: key)
            XCTAssertEqual(settle(databaseExists: false), .keptOldDefault, key)
            XCTAssertEqual(chordAtLaunch, oldDefault, key)
        }
    }

    func testUpdateLeavesARecordedShortcutUntouched() {
        let stored = custom.encoded()
        defaults.set(stored, forKey: action.defaultsKey)
        XCTAssertEqual(settle(databaseExists: true), .keptUserChoice)
        XCTAssertEqual(defaults.data(forKey: action.defaultsKey), stored)
        XCTAssertEqual(chordAtLaunch, custom)
    }

    func testUpdateLeavesATurnedOffShortcutOff() {
        defaults.set(true, forKey: action.disabledKey)
        XCTAssertEqual(settle(databaseExists: true), .keptUserChoice)
        XCTAssertNil(chordAtLaunch)
        XCTAssertNil(defaults.data(forKey: action.defaultsKey))
    }

    func testUpdateReplacesUnreadableDataWithTheOldDefaultThatWasInUse() {
        defaults.set(Data("nope".utf8), forKey: action.defaultsKey)
        XCTAssertEqual(settle(databaseExists: true), .keptOldDefault)
        XCTAssertEqual(chordAtLaunch, oldDefault)
    }

    // MARK: Reset

    func testResetAfterAnUpdateMovesToTheNewDefaultForGood() {
        XCTAssertEqual(settle(databaseExists: true), .keptOldDefault)
        let center = HotKeyCenter(defaults: defaults)
        defer { center.unregisterAll() }
        center.resetChord(for: action)
        XCTAssertEqual(center.chords[action], newDefault)
        XCTAssertEqual(settle(databaseExists: true), .alreadySettled)
        XCTAssertEqual(chordAtLaunch, newDefault)
    }

    func testTheMarkerIsNotResetOrExported() {
        XCTAssertFalse(AppSettings.Keys.allPersisted.contains(PanelShortcutDefault.settledKey))
        XCTAssertFalse(SettingsPaneID.allExportableKeys.contains(PanelShortcutDefault.settledKey))
    }

    // MARK: Shared with other apps

    func testTheNewDefaultIsFreeAndTheOldOneIsAllowedButExplained() {
        XCTAssertNil(HotKeyConflicts.conflict(for: newDefault))
        XCTAssertNil(HotKeyConflicts.sharedUse(of: newDefault))
        XCTAssertNil(HotKeyConflicts.conflict(for: oldDefault), "people who use it can keep and record it")
        XCTAssertNotNil(HotKeyConflicts.sharedUse(of: oldDefault))
    }

    func testNoChordIsBothRefusedAndMerelyShared() {
        for entry in HotKeyConflicts.shared {
            XCTAssertNil(HotKeyConflicts.conflict(for: entry.chord), entry.owner)
            XCTAssertTrue(entry.chord.isValid, entry.owner)
        }
    }

    func testMessageNamesTheOtherUseAndTheWayOut() throws {
        defaults.set(oldDefault.encoded(), forKey: action.defaultsKey)
        let center = HotKeyCenter(defaults: defaults)
        let message = try XCTUnwrap(center.sharedUseMessage(for: action))
        XCTAssertTrue(message.hasPrefix("\u{21E7}\u{2318}V is also Paste without Formatting in Google Docs"), message)
        XCTAssertTrue(message.hasSuffix("Reset changes it to \u{2303}\u{21E7}\u{2318}V."), message)
        let spoken = try XCTUnwrap(center.sharedUseMessage(for: action, spoken: true))
        XCTAssertTrue(spoken.hasPrefix("Shift Command V is also"), spoken)
        XCTAssertTrue(spoken.hasSuffix("Reset changes it to Control Shift Command V."), spoken)
    }

    func testMessageOnlyOffersResetWhereThereIsADefault() throws {
        defaults.set(oldDefault.encoded(), forKey: HotKeyAction.pastePlain.defaultsKey)
        let center = HotKeyCenter(defaults: defaults)
        XCTAssertNil(center.sharedUseMessage(for: action), "the new default has nothing to explain")
        XCTAssertFalse(try XCTUnwrap(center.sharedUseMessage(for: .pastePlain)).contains("Reset"))
        XCTAssertNil(center.sharedUseMessage(for: .pastePrevious), "a binding that is off has no message")
    }
}
