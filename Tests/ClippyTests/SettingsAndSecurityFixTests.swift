import GRDB
import LocalAuthentication
import XCTest
import os
@testable import Clippy

private struct CauseError: LocalizedError {
    var errorDescription: String? { "disk is read-only" }
}

/// Fixes for the Settings / Security slice: pane key coverage, App Lock on enable, retention save and run
/// failures, maintenance and storage failure wording, audit export skips, and removal of dead settings.
@MainActor
final class SettingsAndSecurityFixTests: XCTestCase {

    // MARK: Helpers

    private func scratchSuiteNamed() -> (suite: UserDefaults, name: String) {
        let name = "clippy-settings-fix-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        return (suite, name)
    }

    private func scratchSuite() -> UserDefaults { scratchSuiteNamed().suite }

    private func tempDirectory(_ label: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clippy-\(label)-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Clippy")
    }

    private func sourceText(_ relative: String) throws -> String {
        guard let text = try? String(contentsOf: sources.appendingPathComponent(relative), encoding: .utf8) else {
            throw XCTSkip("sources not reachable from the test bundle")
        }
        return text
    }

    // MARK: 1. Every key a Settings control writes is in a pane's key list

    /// Keys written by Settings controls, with the pane that shows the control. Derived from the constants the
    /// controls use (the preference types), not from a hand-typed list of strings.
    private var controlKeys: [(key: String, pane: SettingsPaneID)] {
        var out: [(key: String, pane: SettingsPaneID)] = []
        out += EditorPreferences.Key.all.map { (key: $0, pane: SettingsPaneID.editor) }
        out += AppLockPreferences.allKeys.map { (key: $0, pane: SettingsPaneID.security) }
        out += (RetentionPreferences.allKeys + StorageCeiling.allKeys).map { (key: $0, pane: SettingsPaneID.history) }
        out += SuggestionTuning.allKeys.map { (key: $0, pane: SettingsPaneID.intelligence) }
        out += AppendPreferences.Key.all.map { (key: $0, pane: SettingsPaneID.paste) }
        return out
    }

    func testEveryControlKeyIsListedByThePaneThatShowsIt() {
        XCTAssertGreaterThan(controlKeys.count, 10, "the per-type key lists went empty")
        let shown = Set(SettingsPaneID.allCases.flatMap(\.keys))
        XCTAssertTrue(Set(controlKeys.map(\.key)).isSubset(of: shown),
                      "keys no pane lists: \(Set(controlKeys.map(\.key)).subtracting(shown).sorted())")
        for (key, pane) in controlKeys {
            XCTAssertTrue(pane.keys.contains(key), "\(key) is written by a control in \(pane.rawValue) but the pane does not list it")
            XCTAssertTrue(pane.resetKeys.contains(key), "Reset This Pane skips \(key)")
            XCTAssertTrue(SettingsPaneID.allExportableKeys.contains(key), "Export skips and Import rejects \(key)")
        }
    }

    func testEditorKeyListMatchesWhatTheEditorActuallyWrites() {
        let (suite, name) = scratchSuiteNamed()
        let prefs = EditorPreferences(defaults: suite)
        prefs.zoomIn(from: 13)
        prefs.showsLineNumbers = false
        prefs.previewVisible = false
        for category in [EditorContentCategory.code, .prose] {
            prefs.setWraps(true, for: category)
            prefs.setChecksSpelling(true, for: category)
            prefs.setUsesSmartSubstitutions(true, for: category)
        }
        let written = Set((suite.persistentDomain(forName: name) ?? [:]).keys)
        XCTAssertEqual(written, Set(EditorPreferences.Key.all))
        for key in written { XCTAssertTrue(SettingsPaneID.editor.keys.contains(key), key) }
    }

    func testAppLockAndRetentionKeyListsMatchWhatTheyWrite() {
        let (suite, name) = scratchSuiteNamed()
        let lock = AppLockPreferences(defaults: suite, managed: .none)
        lock.isEnabled = true
        lock.idleMinutes = 9
        let retention = RetentionPreferences(defaults: suite, managed: .none)
        retention.rules = RetentionRules(isEnabled: true, forgetAfterDays: 3)
        let written = Set((suite.persistentDomain(forName: name) ?? [:]).keys)
        XCTAssertEqual(written, [AppLockPreferences.enabledKey, AppLockPreferences.idleMinutesKey, RetentionPreferences.rulesKey])
        for key in written { XCTAssertTrue(SettingsPaneID.allExportableKeys.contains(key), key) }
    }

    // MARK: 2. App Lock

    @MainActor
    private final class ResultAuthenticator: AppLockAuthenticator {
        let result: AppLockAuthResult
        init(_ result: AppLockAuthResult) { self.result = result }
        func authenticate(reason: String, completion: @escaping @MainActor (Bool) -> Void) { completion(result == .success) }
        func authenticateWithResult(reason: String, completion: @escaping @MainActor (AppLockAuthResult) -> Void) { completion(result) }
    }

    private func makeLock(enabled: Bool, auth: AppLockAuthenticator) -> (AppLock, AppLockPreferences) {
        let prefs = AppLockPreferences(defaults: scratchSuite(), managed: .none)
        prefs.isEnabled = enabled
        let audit = AuditLog(directory: tempDirectory("applock-audit"))
        return (AppLock(preferences: prefs, authenticator: auth, audit: audit), prefs)
    }

    func testEnablingAppLockLocksImmediately() {
        let (lock, prefs) = makeLock(enabled: false, auth: ResultAuthenticator(.success))
        defer { lock.stop() }
        XCTAssertFalse(lock.isLocked)
        prefs.isEnabled = true
        lock.preferencesChanged()
        XCTAssertTrue(lock.isLocked, "turning the feature on must lock now, not when the idle timer fires")
        XCTAssertTrue(lock.panelWillShow())
    }

    func testChangingIdleMinutesWhileUnlockedDoesNotRelock() {
        let (lock, prefs) = makeLock(enabled: true, auth: ResultAuthenticator(.success))
        defer { lock.stop() }
        lock.unlock()
        XCTAssertFalse(lock.isLocked)
        prefs.idleMinutes = 10
        lock.preferencesChanged()
        XCTAssertFalse(lock.isLocked, "only the off-to-on transition locks")
    }

    func testReEnablingAfterDisablingLocksAgain() {
        let (lock, prefs) = makeLock(enabled: true, auth: ResultAuthenticator(.success))
        defer { lock.stop() }
        prefs.isEnabled = false
        lock.preferencesChanged()
        XCTAssertFalse(lock.isLocked)
        prefs.isEnabled = true
        lock.preferencesChanged()
        XCTAssertTrue(lock.isLocked)
    }

    func testNoPasscodeIsExplainedInsteadOfFailedOrCancelled() {
        let error = NSError(domain: LAError.errorDomain, code: LAError.Code.passcodeNotSet.rawValue)
        guard case .unavailable(let message) = LocalAuthenticator.failure(for: error) else {
            return XCTFail("a missing passcode is 'unavailable', not a failed attempt")
        }
        XCTAssertTrue(message.localizedCaseInsensitiveContains("password"))
        XCTAssertFalse(message.localizedCaseInsensitiveContains("cancelled"))
        let cancel = NSError(domain: LAError.errorDomain, code: LAError.Code.userCancel.rawValue)
        XCTAssertEqual(LocalAuthenticator.failure(for: cancel), .cancelled)
    }

    func testUnlockKeepsTheReasonTheAttemptFailed() {
        let reason = LocalAuthenticator.noPasscodeMessage
        let (lock, _) = makeLock(enabled: true, auth: ResultAuthenticator(.unavailable(reason)))
        lock.unlock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertTrue(lock.lastAttemptFailed)
        XCTAssertEqual(lock.lastFailureMessage, reason)
    }

    /// Old LockView showed a fixed "Authentication failed or was cancelled." and ignored `lastFailureMessage`.
    func testLockScreenShowsTheReasonTheAttemptFailed() {
        let reason = LocalAuthenticator.noPasscodeMessage
        let (lock, _) = makeLock(enabled: true, auth: ResultAuthenticator(.unavailable(reason)))
        lock.unlock()
        XCTAssertEqual(LockView.failureText(reason: lock.lastFailureMessage), reason,
                       "the lock view must show why (no passcode set), not the generic line")
        XCTAssertEqual(LockView.failureText(reason: nil), "Authentication failed or was cancelled.")
        XCTAssertEqual(LockView.failureText(reason: ""), "Authentication failed or was cancelled.")
    }

    // MARK: 3. Retention

    private struct Boom: Error {}

    func testFailedEncodeNeverClearsStoredRules() throws {
        let suite = scratchSuite()
        let stored = RetentionRules(isEnabled: true, forgetAfterDays: 30)
        let good = RetentionPreferences(defaults: suite, managed: .none)
        good.rules = stored
        let broken = RetentionPreferences(defaults: suite, managed: .none, encode: { _ in throw Boom() })
        XCTAssertThrowsError(try broken.save(RetentionRules()), "the failure must reach the caller")
        XCTAssertEqual(good.rules, stored, "a failed save must leave the stored rules alone")
        broken.rules = RetentionRules()
        XCTAssertEqual(good.rules, stored, "the setter used to write nil here, clearing every rule")
        XCTAssertNotNil(suite.data(forKey: RetentionPreferences.rulesKey))
    }

    func testScheduledRunReportsClipsItCouldNotDeleteOnce() throws {
        let database = try makeTestDatabase(self)
        var clip = makeTextClip("old", createdAt: Date(timeIntervalSinceNow: -10 * 86_400))
        try database.saveCapturedClip(&clip, cap: 1000)
        let prefs = RetentionPreferences(defaults: scratchSuite(), managed: .none)
        prefs.rules = RetentionRules(isEnabled: true, forgetAfterDays: 1)
        // A read-only database makes every delete fail.
        try database.dbQueue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA query_only = ON") }
        let reported = OSAllocatedUnfairLock<[String]>(initialState: [])
        let service = RetentionService(database: database, preferences: prefs,
                                       audit: AuditLog(directory: tempDirectory("retention-audit")),
                                       onFailure: { message in reported.withLock { $0.append(message) } })
        let result = service.applyPersistedRules()
        XCTAssertEqual(result?.failed.count, 1)
        XCTAssertEqual(reported.withLock { $0 }.count, 1, "the failed scheduled run used to be invisible")
        service.applyPersistedRules()
        XCTAssertEqual(reported.withLock { $0 }.count, 1, "an hourly run that keeps failing reports once")
    }

    func testRetentionTogglesDoNotSwallowRefusedEdits() throws {
        let section = try sourceText("UI/Settings/Panes/SecurityRetentionSection.swift")
        XCTAssertFalse(section.contains("try? apply("), "a refused rule edit must reach the pane notice")
        XCTAssertFalse(try sourceText("Security/RetentionRules.swift").contains("set(try?"), "an encode failure must not write nil")
        XCTAssertFalse(try sourceText("Security/RetentionService.swift").contains("try? apply("))
    }

    // MARK: 3. Maintenance, storage and audit export

    func testFailedSweepKeepsTheOrphanCountAndNamesTheCause() {
        let update = OrphanMediaOutcome.afterSweep(.failure(CauseError()), previousCount: 7)
        XCTAssertEqual(update.count, 7, "nothing was removed, so the orphans are still there")
        XCTAssertTrue(update.text.contains("disk is read-only"))
        XCTAssertEqual(update.notice?.severity, .danger)
        XCTAssertTrue(update.notice?.message.contains("disk is read-only") == true)
        let report = OrphanMediaReport(orphanedFiles: ["a", "b"], orphanedBytes: 10, missingFiles: [], removedCount: 2)
        XCTAssertEqual(OrphanMediaOutcome.afterSweep(.success(report), previousCount: 2).count, 0)
    }

    func testFailedScanShowsTheCauseAndKeepsTheCount() {
        let update = OrphanMediaOutcome.afterScan(.failure(CauseError()), previousCount: 3)
        XCTAssertEqual(update.count, 3)
        XCTAssertTrue(update.text.contains("disk is read-only"))
        XCTAssertEqual(update.notice?.severity, .danger)
    }

    func testStorageUsageFailureIsShownNotBlank() {
        let failed = StorageUsageLoad.load { throw CauseError() }
        XCTAssertNil(failed.usage)
        XCTAssertTrue(StorageUsageLoad.detail(usage: failed.usage, error: failed.error).contains("disk is read-only"))
        let ok = StorageUsageLoad.load { StorageUsage(count: 5, ceiling: 100) }
        XCTAssertNil(ok.error)
        XCTAssertEqual(StorageUsageLoad.detail(usage: ok.usage, error: ok.error), "5 of 100")
    }

    func testAuditExportReportsEntriesItCouldNotRead() throws {
        let dir = tempDirectory("audit-export")
        let log = AuditLog(directory: dir)
        log.record(actor: "test", action: "one", detail: "", clipIDs: [1])
        log.record(actor: "test", action: "two", detail: "", clipIDs: [2])
        let file = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "jsonl" })
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("this line is not json\n".utf8))
        try handle.close()

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("clippy-audit-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: out) }
        let report = try log.exportReport(to: out, format: .json)
        XCTAssertEqual(report.exported, 2)
        XCTAssertEqual(report.skippedLines, 1, "the undecodable line used to vanish while the UI said 'Exported 2'")
        XCTAssertEqual(report.unreadableFiles, [])

        let notice = AuditExportMessage.notice(for: report)
        XCTAssertEqual(notice.severity, .warning)
        XCTAssertTrue(notice.message.contains("Skipped 1 unreadable line"), notice.message)
        XCTAssertEqual(try log.export(to: out, format: .csv), 2, "export(to:format:) keeps returning the exported count")
    }

    func testCleanAuditExportIsPlainSuccess() {
        let notice = AuditExportMessage.notice(for: AuditLog.ExportReport(exported: 3, skippedLines: 0, unreadableFiles: []))
        XCTAssertEqual(notice.severity, .success)
        XCTAssertEqual(notice.message, "Exported 3 entries.")
    }

    // MARK: 4. Dead settings

    func testDeadAccessorsAndWritesAreGone() throws {
        let appSettings = try sourceText("Support/AppSettings.swift")
        for name in ["var aiModel", "var aiBaseURL", "var aiAzureAPIVersion", "managedAiBaseURL"] {
            XCTAssertFalse(appSettings.contains(name), "\(name) has no reader outside the legacy migration")
        }
        XCTAssertFalse(try sourceText("Support/AutomationSettings.swift").contains("cliInstallPath"))
        XCTAssertFalse(try sourceText("UI/Automation/AutomationSettingsSections.swift").contains("cliInstallPath"))
        // The migration still reads the legacy keys by name.
        let store = try sourceText("AI/Providers/AIProviderStore.swift")
        XCTAssertTrue(store.contains("legacyBaseURL") && store.contains("legacyModel") && store.contains("legacyAPIVersion"))
    }
}
