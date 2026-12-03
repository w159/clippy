import ServiceManagement
import SwiftUI
import UserNotifications
import XCTest
@testable import Clippy

/// Thread-safe recorder for closures that run on worker queues.
private final class Recorder<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []
    func record(_ value: Value) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [Value] { lock.lock(); defer { lock.unlock() }; return storage }
}

// MARK: - Sidebar keyboard (features 1 and 2)

/// `SidebarKeyCommand.resolve` is the decision `CategorySidePane.handleKey` executes.
final class SidebarKeyCommandTests: XCTestCase {
    private let rows: [SidebarRowID] = [.history, .category(1), .category(2), .scripts, .newCategory]

    private func resolve(_ key: KeyEquivalent, characters: String = "", modifiers: EventModifiers = [],
                         focus: SidebarRowID? = nil, canUndo: Bool = false, isRenaming: Bool = false) -> SidebarKeyCommand {
        SidebarKeyCommand.resolve(key: key, characters: characters, modifiers: modifiers, focus: focus, rows: rows,
                                  categoryIDs: [1, 2], canUndo: canUndo, isRenaming: isRenaming)
    }

    func testDownArrowMovesFocusToTheNextRowAndUpArrowToThePreviousOne() {
        XCTAssertEqual(resolve(.downArrow, focus: .category(1)), .moveFocus(.category(2)))
        XCTAssertEqual(resolve(.upArrow, focus: .category(2)), .moveFocus(.category(1)))
    }

    func testArrowsClampAtTheEndsAndStartAtTheFirstRowWhenNothingIsFocused() {
        XCTAssertEqual(resolve(.upArrow, focus: .history), .moveFocus(.history))
        XCTAssertEqual(resolve(.downArrow, focus: .newCategory), .moveFocus(.newCategory))
        XCTAssertEqual(resolve(.downArrow, focus: nil), .moveFocus(.history))
    }

    func testReturnActivatesTheFocusedRow() {
        XCTAssertEqual(resolve(.return, focus: .scripts), .activate(.scripts))
        XCTAssertEqual(resolve(.return, focus: nil), .ignored)
    }

    func testSpaceActivatesTheFocusedRowLikeReturn() {
        XCTAssertEqual(resolve(.space, characters: " ", focus: .category(2)), .activate(.category(2)))
        XCTAssertEqual(resolve(.space, characters: " ", focus: .newCategory), .activate(.newCategory))
        XCTAssertEqual(resolve(.space, characters: " ", focus: nil), .ignored, "no focused row: Space must fall through")
    }

    func testTabMovesToSearchAndShiftTabBackToTheList() {
        XCTAssertEqual(resolve(.tab), .tabForward)
        XCTAssertEqual(resolve(.tab, modifiers: .shift), .tabBackward)
    }

    func testDeleteAsksToDeleteOnlyAFocusedExistingCategory() {
        XCTAssertEqual(resolve(.delete, focus: .category(2)), .confirmDelete(2))
        XCTAssertEqual(resolve(.deleteForward, focus: .category(1)), .confirmDelete(1))
        XCTAssertEqual(resolve(.delete, focus: .history), .ignored, "History is not a category")
        XCTAssertEqual(resolve(.delete, focus: .category(99)), .ignored, "unknown category id")
        XCTAssertEqual(resolve(.delete, focus: nil), .ignored)
    }

    func testRenamingSwallowsEveryKeyForTheSidebar() {
        XCTAssertEqual(resolve(.downArrow, focus: .history, isRenaming: true), .ignored)
        XCTAssertEqual(resolve(.return, focus: .history, isRenaming: true), .ignored)
        XCTAssertEqual(resolve(.space, focus: .history, isRenaming: true), .ignored)
    }

    func testCommandZUndoesOnlyWhenThereIsSomethingToUndo() {
        XCTAssertEqual(resolve(KeyEquivalent("z"), characters: "z", modifiers: .command, canUndo: true), .undo)
        XCTAssertEqual(resolve(KeyEquivalent("z"), characters: "z", modifiers: .command, canUndo: false), .ignored)
    }

    func testF2RenamesTheFocusedCategory() {
        XCTAssertEqual(resolve(KeyEquivalent("\u{F705}"), characters: "\u{F705}", focus: .category(1)), .rename(1))
        XCTAssertEqual(resolve(KeyEquivalent("\u{F705}"), characters: "\u{F705}", focus: .scripts), .ignored)
    }
}

// MARK: - Capture notification (feature 3)

@MainActor
final class CaptureNotifierTests: XCTestCase {
    private var saved: CaptureNotifier.Delivery!

    override func setUp() {
        super.setUp()
        saved = CaptureNotifier.delivery
    }

    override func tearDown() {
        CaptureNotifier.delivery = saved
        super.tearDown()
    }

    private func install(isAppBundle: Bool, granted: Bool) -> (posted: Recorder<UNNotificationRequest>, authRequests: Recorder<Void>) {
        let posted = Recorder<UNNotificationRequest>()
        let auth = Recorder<Void>()
        CaptureNotifier.delivery = CaptureNotifier.Delivery(
            isAppBundle: { isAppBundle },
            requestAuthorization: { completion in auth.record(()); completion(granted) },
            add: { posted.record($0) })
        return (posted, auth)
    }

    func testPostDeliversTitleAndBodyWhenAuthorized() throws {
        let recorders = install(isAppBundle: true, granted: true)
        CaptureNotifier.post(title: "Sensitive clip cleared", body: "Removed after 60 seconds")
        let request = try XCTUnwrap(recorders.posted.values.first)
        XCTAssertEqual(recorders.posted.values.count, 1)
        XCTAssertEqual(request.content.title, "Sensitive clip cleared")
        XCTAssertEqual(request.content.body, "Removed after 60 seconds")
        XCTAssertNil(request.trigger, "banner shows immediately")
    }

    func testPostDoesNothingOutsideAnAppBundle() {
        let recorders = install(isAppBundle: false, granted: true)
        CaptureNotifier.post(title: "t", body: "b")
        XCTAssertTrue(recorders.posted.values.isEmpty)
        XCTAssertTrue(recorders.authRequests.values.isEmpty, "must not even ask for authorization without a bundle")
    }

    func testPostIsSuppressedWhenTheUserDeniedNotifications() {
        let recorders = install(isAppBundle: true, granted: false)
        CaptureNotifier.post(title: "t", body: "b")
        XCTAssertEqual(recorders.authRequests.values.count, 1)
        XCTAssertTrue(recorders.posted.values.isEmpty)
    }
}

// MARK: - Snippet expansion (feature 4)

@MainActor
final class SnippetExpansionTests: XCTestCase {
    private var savedDefaults: UserDefaults!
    private var store: SnippetStore!
    private var expander: SnippetExpander!
    private var deleted = Recorder<Int>()
    private var typed = Recorder<String>()
    private var movedLeft = Recorder<Int>()
    private var finished: XCTestExpectation?

    override func setUp() {
        super.setUp()
        savedDefaults = SnippetSettings.defaults
        let name = "clippy-snippet-expansion-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        SnippetSettings.defaults = suite
        SnippetSettings.triggerMode = .immediate
        SnippetSettings.isCaseSensitive = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clippy-snippets-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        store = SnippetStore(fileURL: dir.appendingPathComponent("snippets.json"))
        expander = SnippetExpander(store: store)
        expander.activeOverride = { true }
        let deleted = self.deleted, typed = self.typed, movedLeft = self.movedLeft
        expander.output = SnippetExpander.KeyOutput(
            deleteBackward: { deleted.record($0) },
            type: { text in typed.record(text); return { true } },
            moveLeft: { [weak self] count in
                movedLeft.record(count)
                // moveLeft is the last step of an expansion.
                DispatchQueue.main.async { self?.finished?.fulfill() }
            })
    }

    override func tearDown() {
        SnippetSettings.defaults = savedDefaults
        super.tearDown()
    }

    private func addSnippet(_ abbreviation: String, body: String) throws -> Snippet {
        let snippet = Snippet(abbreviation: abbreviation, title: abbreviation, body: body)
        try store.add(snippet)
        expander.reloadSnippets()
        return snippet
    }

    private func type(_ text: String, modifierHeld: Bool = false) {
        for character in text { expander.process(.character(character), modifierHeld: modifierHeld) }
    }

    /// Lets any scheduled (or wrongly scheduled) expansion run.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

    func testTypingATriggerDeletesTheAbbreviationAndTypesTheBody() throws {
        let snippet = try addSnippet(";sig", body: "Best regards")
        finished = expectation(description: "expansion finished")
        type("hi ;sig")
        wait(for: [finished!], timeout: 5)
        XCTAssertEqual(deleted.values, [4], "backspaces must equal the abbreviation length")
        XCTAssertEqual(typed.values, ["Best regards"])
        XCTAssertEqual(movedLeft.values, [0])
        let end = Date().addingTimeInterval(2)
        while store.snippets.first(where: { $0.id == snippet.id })?.useCount != 1, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(store.snippets.first { $0.id == snippet.id }?.useCount, 1)
    }

    func testDelimiterModeAlsoDeletesTheDelimiterThatCommittedTheTrigger() throws {
        SnippetSettings.triggerMode = .onDelimiter
        _ = try addSnippet(";sig", body: "Thanks")
        finished = expectation(description: "expansion finished")
        type(";sig ")
        wait(for: [finished!], timeout: 5)
        XCTAssertEqual(deleted.values, [5])
        XCTAssertEqual(typed.values, ["Thanks"])
    }

    func testCursorPlaceholderMovesTheCaretBackByTheTextAfterIt() throws {
        _ = try addSnippet(";par", body: "(a{cursor}bc)")
        finished = expectation(description: "expansion finished")
        type(";par")
        wait(for: [finished!], timeout: 5)
        XCTAssertEqual(typed.values, ["(abc)"])
        XCTAssertEqual(movedLeft.values, [3])
    }

    func testTextThatMatchesNoSnippetProducesNoKeystrokes() throws {
        _ = try addSnippet(";sig", body: "Best regards")
        type("hello world ;si")
        settle()
        XCTAssertTrue(deleted.values.isEmpty)
        XCTAssertTrue(typed.values.isEmpty)
    }

    func testActiveOverrideSuppressesExpansion() throws {
        // `activeOverride` replaces the guard check (`isActive`), so a false override must suppress expansion.
        _ = try addSnippet(";sig", body: "Best regards")
        expander.activeOverride = { false }
        type(";sig")
        settle()
        XCTAssertTrue(deleted.values.isEmpty)
        XCTAssertTrue(typed.values.isEmpty)
    }

    func testInactivePeriodClearsTheTypedBufferSoALaterTailDoesNotMatch() throws {
        _ = try addSnippet(";sig", body: "Best regards")
        type(";si")
        expander.activeOverride = { false }
        type("x")
        expander.activeOverride = { true }
        type("g")
        settle()
        XCTAssertTrue(typed.values.isEmpty)
    }

    func testHeldModifierBreaksTheTypedRun() throws {
        _ = try addSnippet(";sig", body: "Best regards")
        type(";si")
        type("g", modifierHeld: true)
        type("g")
        settle()
        XCTAssertTrue(typed.values.isEmpty)
    }

    func testBackspaceRemovesTheLastTypedCharacterFromTheMatchBuffer() throws {
        _ = try addSnippet(";sig", body: "Best regards")
        finished = expectation(description: "expansion finished")
        type(";sid")
        expander.process(.delete, modifierHeld: false)
        type("g")
        wait(for: [finished!], timeout: 5)
        XCTAssertEqual(typed.values, ["Best regards"])
    }

    func testNavigationKeyBreaksTheTypedRun() throws {
        _ = try addSnippet(";sig", body: "Best regards")
        type(";si")
        expander.process(.other, modifierHeld: false)
        type("g")
        settle()
        XCTAssertTrue(typed.values.isEmpty)
    }
}

// MARK: - Script external editor (feature 5)

@MainActor
final class ScriptExternalEditorTests: XCTestCase {
    private var launched: [URL] = []
    private var savedLauncher: (@MainActor (URL) -> Bool)!
    private var script: Script!

    override func setUp() {
        super.setUp()
        let editor = ScriptExternalEditor.shared
        savedLauncher = editor.launcher
        launched = []
        editor.launcher = { [unowned self] url in launched.append(url); return true }
        script = Script(name: "My Script!", interpreter: .python3, body: "print(1)\n")
    }

    override func tearDown() {
        ScriptExternalEditor.shared.stop(scriptID: script.id)
        ScriptExternalEditor.shared.launcher = savedLauncher
        super.tearDown()
    }

    func testOpenWritesThePrivateTempFileAndLaunchesTheEditorOnIt() throws {
        XCTAssertTrue(ScriptExternalEditor.shared.open(script) { _ in })
        let url = try XCTUnwrap(launched.first)
        XCTAssertEqual(launched.count, 1)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "print(1)\n")
        XCTAssertEqual(url.pathExtension, "py", "extension follows the interpreter")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("My-Script--"), "name is sanitised: \(url.lastPathComponent)")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testOpenReportsFailureWhenNoEditorCouldBeLaunched() {
        ScriptExternalEditor.shared.launcher = { _ in false }
        XCTAssertFalse(ScriptExternalEditor.shared.open(script) { _ in })
    }

    func testReopeningReusesTheSameFileInsteadOfWritingANewOne() throws {
        ScriptExternalEditor.shared.open(script) { _ in }
        ScriptExternalEditor.shared.open(script) { _ in }
        XCTAssertEqual(launched.count, 2)
        XCTAssertEqual(launched[0], launched[1])
    }

    func testSavingInTheEditorDeliversTheNewTextToOnChange() throws {
        let received = expectation(description: "onChange")
        var texts: [String] = []
        ScriptExternalEditor.shared.open(script) { text in
            texts.append(text)
            received.fulfill()
        }
        let url = try XCTUnwrap(launched.first)
        try "print(2)\n".write(to: url, atomically: false, encoding: .utf8)
        wait(for: [received], timeout: 5)
        XCTAssertEqual(texts.last, "print(2)\n")
    }

    func testStopDeletesTheTempFile() throws {
        ScriptExternalEditor.shared.open(script) { _ in }
        let url = try XCTUnwrap(launched.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        ScriptExternalEditor.shared.stop(scriptID: script.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

// MARK: - Launch at login (feature 6)

final class LaunchAtLoginTests: XCTestCase {
    private final class FakeService: @unchecked Sendable {
        private let lock = NSLock()
        private var _status: SMAppService.Status
        var registerError: Error?
        private(set) var registerCalls = 0
        private(set) var unregisterCalls = 0
        private(set) var openCalls = 0
        init(_ status: SMAppService.Status) { _status = status }
        var status: SMAppService.Status {
            get { lock.lock(); defer { lock.unlock() }; return _status }
            set { lock.lock(); _status = newValue; lock.unlock() }
        }
        var service: LaunchAtLogin.Service {
            LaunchAtLogin.Service(
                status: { self.status },
                register: {
                    self.registerCalls += 1
                    if let error = self.registerError { throw error }
                    self.status = .enabled
                },
                unregister: { self.unregisterCalls += 1; self.status = .notRegistered },
                openSettings: { self.openCalls += 1 })
        }
    }

    private var saved: LaunchAtLogin.Service!

    override func setUp() {
        super.setUp()
        saved = LaunchAtLogin.service
    }

    override func tearDown() {
        LaunchAtLogin.service = saved
        super.tearDown()
    }

    private func install(_ status: SMAppService.Status) -> FakeService {
        let fake = FakeService(status)
        LaunchAtLogin.service = fake.service
        return fake
    }

    func testEnablingRegistersTheLoginItem() throws {
        let fake = install(.notRegistered)
        try LaunchAtLogin.set(true)
        XCTAssertEqual(fake.registerCalls, 1)
        XCTAssertEqual(LaunchAtLogin.status, .enabled)
    }

    func testEnablingWhenAlreadyEnabledDoesNotRegisterAgain() throws {
        let fake = install(.enabled)
        try LaunchAtLogin.set(true)
        XCTAssertEqual(fake.registerCalls, 0)
    }

    func testDisablingUnregistersAnEnabledOrPendingApprovalItem() throws {
        for status in [SMAppService.Status.enabled, .requiresApproval] {
            let fake = install(status)
            try LaunchAtLogin.set(false)
            XCTAssertEqual(fake.unregisterCalls, 1, "status \(status.rawValue)")
            XCTAssertEqual(LaunchAtLogin.status, .disabled)
        }
    }

    func testDisablingWhenNotRegisteredDoesNothing() throws {
        let fake = install(.notRegistered)
        try LaunchAtLogin.set(false)
        XCTAssertEqual(fake.unregisterCalls, 0)
    }

    func testRegistrationErrorIsSurfacedAndStatusStaysDisabled() {
        let fake = install(.notRegistered)
        fake.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        XCTAssertThrowsError(try LaunchAtLogin.set(true)) { error in
            XCTAssertEqual((error as NSError).domain, "SMAppServiceErrorDomain")
        }
        XCTAssertEqual(LaunchAtLogin.status, .disabled)
    }

    func testStatusIsReadFromTheSystemEachTimeAndMapped() {
        let fake = install(.enabled)
        XCTAssertEqual(LaunchAtLogin.status, .enabled)
        fake.status = .requiresApproval
        XCTAssertEqual(LaunchAtLogin.status, .requiresApproval)
        fake.status = .notFound
        XCTAssertEqual(LaunchAtLogin.status, .notFound)
        fake.status = .notRegistered
        XCTAssertEqual(LaunchAtLogin.status, .disabled)
    }

    func testOpenSystemSettingsOpensLoginItems() {
        let fake = install(.enabled)
        LaunchAtLogin.openSystemSettings()
        XCTAssertEqual(fake.openCalls, 1)
    }
}

// MARK: - Sparkle update check (feature 7)

@MainActor
final class UpdateCheckModelTests: XCTestCase {
    @MainActor private final class FakeUpdater: UpdateChecking {
        var canCheckForUpdates: Bool
        private(set) var checks = 0
        init(canCheck: Bool) { canCheckForUpdates = canCheck }
        func checkForUpdates() { checks += 1 }
    }

    func testButtonStartsExactlyOneUpdateCheck() {
        let updater = FakeUpdater(canCheck: true)
        let model = UpdateCheckModel(checker: updater)
        XCTAssertFalse(model.isDisabled)
        model.perform()
        XCTAssertEqual(updater.checks, 1)
    }

    func testButtonIsDisabledWhileTheUpdaterCannotCheck() {
        let updater = FakeUpdater(canCheck: false)
        let model = UpdateCheckModel(checker: updater)
        XCTAssertTrue(model.isDisabled)
        updater.canCheckForUpdates = true
        XCTAssertFalse(model.isDisabled, "disabled state is read live from the updater")
    }
}

// MARK: - Settings "Reset This Pane" (feature 8)

@MainActor
final class SettingsResetPaneTests: XCTestCase {
    private var suite: UserDefaults!
    private var suiteName: String!
    private var savedManaged: ManagedPreferences!

    override func setUp() {
        super.setUp()
        savedManaged = AppSettings.managed
        AppSettings.managed = .none
        suiteName = "clippy-reset-pane-\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        AppSettings.managed = savedManaged
        super.tearDown()
    }

    private var stored: [String: Any] { suite.persistentDomain(forName: suiteName) ?? [:] }

    private let capturePaneKey = AppSettings.Keys.maxImageSizeMB
    private let dataPaneKey = AppSettings.Keys.iCloudSyncEnabled
    private let snippetsPaneKey = "clippy.snippets.expansionEnabled"

    func testResettingAPaneRemovesExactlyThatPanesKeysFromItsSuite() {
        suite.set(7, forKey: capturePaneKey)
        suite.set(true, forKey: dataPaneKey)
        suite.set(true, forKey: snippetsPaneKey)
        suite.set("unrelated", forKey: "someOtherApp.key")
        XCTAssertTrue(SettingsPaneID.capture.resetKeys.contains(capturePaneKey))
        XCTAssertFalse(SettingsPaneID.capture.resetKeys.contains(dataPaneKey))

        AppSettings(defaults: suite).resetKeys(SettingsPaneID.capture.resetKeys)

        XCTAssertNil(stored[capturePaneKey], "the reset pane's key must be removed")
        XCTAssertNotNil(stored[dataPaneKey], "another pane's key must survive")
        XCTAssertNotNil(stored[snippetsPaneKey], "another pane's key must survive")
        XCTAssertEqual(stored["someOtherApp.key"] as? String, "unrelated")
    }

    func testResettingAPaneLeavesManagedKeysAlone() {
        suite.set(true, forKey: dataPaneKey)
        suite.set(true, forKey: AppSettings.Keys.hideOnEscape)
        XCTAssertTrue(SettingsPaneID.data.resetKeys.contains(dataPaneKey))
        AppSettings.managed = .forcing([dataPaneKey])

        AppSettings(defaults: suite).resetKeys(SettingsPaneID.data.resetKeys)

        XCTAssertNotNil(stored[dataPaneKey], "a managed (forced) key must not be removed by a pane reset")
        XCTAssertNotNil(stored[AppSettings.Keys.hideOnEscape])
    }

    func testResettingAPaneRefreshesTheObservedMirrorsToDefaults() {
        suite.set(0.5, forKey: AppSettings.Keys.panelOpacity)
        let settings = AppSettings(defaults: suite)
        XCTAssertEqual(settings.panelOpacity, 0.5, accuracy: 0.0001)
        XCTAssertTrue(SettingsPaneID.appearance.resetKeys.contains(AppSettings.Keys.panelOpacity))

        settings.resetKeys(SettingsPaneID.appearance.resetKeys)

        XCTAssertEqual(settings.panelOpacity, 1.0, accuracy: 0.0001)
        // reloadFromDefaults assigns the default back, and the didSet writes it to defaults.
        XCTAssertEqual(stored[AppSettings.Keys.panelOpacity] as? Double, 1.0)
    }

    func testResettingTheSnippetsPaneClearsItsNonAppSettingsKeys() {
        suite.set(true, forKey: snippetsPaneKey)
        suite.set(true, forKey: dataPaneKey)
        AppSettings(defaults: suite).resetKeys(SettingsPaneID.snippets.resetKeys)
        XCTAssertNil(stored[snippetsPaneKey])
        XCTAssertNotNil(stored[dataPaneKey])
    }
}
