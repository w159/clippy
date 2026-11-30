import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Clippy

/// Apple audit 2026-11-30 fixes: settings window chrome, pane persistence,
/// reserved hotkey chords and the main menu.
@MainActor
final class AppleHIGAuditTests: XCTestCase {
    private func scratchDefaults() -> (UserDefaults, String) {
        let name = "hig.audit.tests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func pump(until condition: () -> Bool) async {
        for _ in 0..<40 where !condition() { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    // MARK: Settings window (S1, S2)

    func testSettingsWindowHasNoMinimizeAndDisabledZoom() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = SettingsShellModel(requestedSection: "", paneDefaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 715, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        AppDelegate.configureSettingsWindow(window, model: model)
        XCTAssertFalse(window.styleMask.contains(.miniaturizable))
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertEqual(window.standardWindowButton(.zoomButton)?.isEnabled, false)
    }

    func testSettingsWindowTitleFollowsSelection() async {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = SettingsShellModel(requestedSection: "", paneDefaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 715, height: 540),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        AppDelegate.configureSettingsWindow(window, model: model)
        XCTAssertEqual(window.title, model.selection.title)
        let other = SettingsPaneID.allCases.first { $0 != model.selection }!
        model.selection = other
        await pump { window.title == other.title }
        XCTAssertEqual(window.title, other.title)
    }

    // MARK: Pane persistence (S3)

    func testSelectedPaneRoundTripsThroughDefaults() async {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = SettingsShellModel(requestedSection: "", paneDefaults: defaults)
        let other = SettingsPaneID.allCases.first { $0 != model.selection }!
        model.selection = other
        await pump { defaults.string(forKey: SettingsShellModel.selectedPaneKey) == other.rawValue }
        XCTAssertEqual(defaults.string(forKey: SettingsShellModel.selectedPaneKey), other.rawValue)
        XCTAssertEqual(SettingsShellModel(requestedSection: "", paneDefaults: defaults).selection, other)
    }

    func testUnknownStoredPaneFallsBackToGeneral() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("no-such-pane", forKey: SettingsShellModel.selectedPaneKey)
        XCTAssertEqual(SettingsShellModel(requestedSection: "", paneDefaults: defaults).selection, .general)
    }

    // MARK: Reserved chords (K2)

    func testNewReservedChordsAreRejected() {
        let cmd = UInt32(cmdKey), ctrl = UInt32(controlKey), opt = UInt32(optionKey), shift = UInt32(shiftKey)
        let chords: [(Int, UInt32)] = [
            (kVK_ANSI_Comma, cmd), (kVK_ANSI_Period, cmd), (kVK_ANSI_H, cmd | opt),
            (kVK_ANSI_D, cmd | opt), (kVK_ANSI_F, cmd | ctrl), (kVK_ANSI_Q, cmd | shift)
        ]
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = HotKeyCenter(defaults: defaults)
        for (key, mods) in chords {
            let chord = HotKeyChord(keyCode: UInt32(key), modifiers: mods)
            XCTAssertNotNil(HotKeyConflicts.conflict(for: chord), "key \(key) mods \(mods)")
            XCTAssertNotNil(center.conflictMessage(for: chord, action: .pastePlain), "key \(key) mods \(mods)")
        }
    }

    // MARK: Main menu (M1, M2)

    func testMainMenuHasWindowMenuAndEllipsisFindTitles() throws {
        _ = NSApplication.shared
        let previousMain = NSApp.mainMenu, previousWindows = NSApp.windowsMenu
        defer { NSApp.mainMenu = previousMain; NSApp.windowsMenu = previousWindows }
        AppDelegate().setupMainMenu()

        let windowMenu = try XCTUnwrap(NSApp.mainMenu?.items.first { $0.title == "Window" }?.submenu)
        XCTAssertTrue(NSApp.windowsMenu === windowMenu)
        let minimize = try XCTUnwrap(windowMenu.items.first { $0.title == "Minimize" })
        XCTAssertEqual(minimize.keyEquivalent, "m")
        XCTAssertEqual(minimize.keyEquivalentModifierMask, .command)
        XCTAssertEqual(minimize.action, #selector(NSWindow.performMiniaturize(_:)))
        XCTAssertEqual(windowMenu.items.first { $0.title == "Zoom" }?.action, #selector(NSWindow.performZoom(_:)))
        XCTAssertEqual(windowMenu.items.last?.action, #selector(NSApplication.arrangeInFront(_:)))

        let editMenu = try XCTUnwrap(NSApp.mainMenu?.items.first { $0.title == "Edit" }?.submenu)
        let findMenu = try XCTUnwrap(editMenu.items.first { $0.title == "Find" }?.submenu)
        let titles = findMenu.items.map(\.title)
        XCTAssertTrue(titles.contains("Find\u{2026}"))
        XCTAssertTrue(titles.contains("Find and Replace\u{2026}"))
        XCTAssertFalse(titles.contains { $0.hasSuffix("...") })
    }
}
