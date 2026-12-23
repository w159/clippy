import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// The shortcut rows in the real Settings and welcome tour: the old default explains what it takes from
/// other apps, and Reset replaces it with a default that has nothing to explain.
extension PanelHarnessTests {
    private func showGeneralSettings(_ appearance: NSAppearance.Name) throws {
        let model = SettingsShellModel(
            requestedSection: "", paneDefaults: try XCTUnwrap(UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")))
        show(SettingsView(model: model), size: Self.settingsWindowSize, appearance: appearance)
        pump(seconds: 0.8)
    }

    private func showTourShortcutStep(_ appearance: NSAppearance.Name) throws {
        let viewModel = OnboardingViewModel(
            defaults: try XCTUnwrap(UserDefaults(suiteName: "clippy.harness.onboarding.\(UUID())")))
        while viewModel.model.current != .hotkey { viewModel.advance() }
        NSApp.appearance = NSAppearance(named: appearance)
        let tour = OnboardingWindowController.makeWindow(
            rootView: OnboardingView(viewModel: viewModel).clippyDesignSystem().environment(\.appearsActive, true))
        tour.appearance = NSAppearance(named: appearance)
        retireWindow()
        present(tour)
        pump(seconds: 0.8)
    }

    func testSharedShortcutIsExplainedUntilReset() throws {
        let center = HotKeyCenter.shared
        defer { center.resetChord(for: .showPanel) }
        let canRead = (try? skipUnlessVisionWorks()) != nil
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            let check = canRead && suffix == "light"

            XCTAssertTrue(center.setChord(.oldPanelDefault, for: .showPanel), "macOS still registers the old default")
            try showGeneralSettings(appearance)
            screenshot("44-shortcut-shared-settings-\(suffix)", compositedOnly: true)
            if check { assertShown("Paste without Formatting") }
            try showTourShortcutStep(appearance)
            screenshot("45-shortcut-shared-tour-\(suffix)")
            if check { assertShown("Paste without Formatting") }

            center.resetChord(for: .showPanel)
            XCTAssertNil(center.errors[.showPanel], "macOS registers the new default")
            XCTAssertEqual(center.chords[.showPanel], .panelDefault)
            try showGeneralSettings(appearance)
            screenshot("46-shortcut-default-settings-\(suffix)", compositedOnly: true)
            if check { assertNotShown("Paste without Formatting") }
            try showTourShortcutStep(appearance)
            screenshot("47-shortcut-default-tour-\(suffix)")
            if check { assertNotShown("Paste without Formatting") }
        }
    }
}
