import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Drives the real settings window with real key events: Cmd-digit pane shortcuts, arrow
/// navigation, search by keyboard and Esc to close. Needs a window server, so it only runs
/// when `CLIPPY_UI_HARNESS=1` (CI sets it on macOS runners).
/// A headless CI runner never activates the app, so a plain window stays non-key and
/// SwiftUI drops keyboard focus and commands. This reports key status as an activated
/// app would; the product window is unchanged.
private final class KeyableWindow: NSWindow {
    override var isKeyWindow: Bool { isVisible }
    override var canBecomeKey: Bool { true }
}

@MainActor
final class SettingsKeyboardHarnessTests: XCTestCase {
    private var window: NSWindow!
    private var model: SettingsShellModel?
    private var originalField: NSSearchField?

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["CLIPPY_UI_HARNESS"] == "1" else {
            throw XCTSkip("Set CLIPPY_UI_HARNESS=1 to drive the settings window")
        }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.activate()
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
    }

    func testSettingsKeyboardJourney() throws {
        let model = SettingsShellModel(
            requestedSection: "",
            paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
        self.model = model
        model.selection = .general
        let window = KeyableWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        pump(seconds: 0.8)

        let field = try XCTUnwrap(Self.searchField(in: window.contentView))
        originalField = field
        pump(until: "search field has focus on open") { (window.firstResponder as? NSTextView)?.delegate === field }

        let panes = SettingsPaneSection.all.flatMap(\.panes)
        key("2", code: 19, flags: .command)
        pump(until: "Cmd-2 selects the second pane") { model.selection == panes[1] }

        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        key("\u{F701}", code: 125, flags: arrow)
        pump(until: "Down selects the third pane") { model.selection == panes[2] }
        key("\u{F700}", code: 126, flags: arrow)
        pump(until: "Up selects the second pane") { model.selection == panes[1] }
        key("\u{F701}", code: 125, flags: arrow)
        pump(until: "Down selects the third pane again") { model.selection == panes[2] }

        let hits = SettingsSearchIndex.search("sound", in: SettingsSearchCatalog.entries)
        let target = try XCTUnwrap((0..<min(hits.count, 3)).first { index in
            guard let pane = SettingsPaneID(rawValue: hits[index].entry.pane) else { return false }
            return pane != panes[2]
        }, "pick a query with a top-3 hit outside the current pane")
        let targetPane = try XCTUnwrap(SettingsPaneID(rawValue: hits[target].entry.pane))
        for character in "sound" { key(String(character), code: Self.keyCodes[character] ?? 0) }
        pump(until: "query reaches the model") { model.query == "sound" }
        for _ in 0..<target { key("\u{F701}", code: 125, flags: arrow) }
        key("\r", code: 36)
        pump(until: "Return opens the highlighted hit's pane") { model.selection == targetPane }
        pump(until: "opening a hit clears the query") { model.query.isEmpty }

        for character in "zz" { key(String(character), code: Self.keyCodes[character] ?? 0) }
        pump(until: "second query reaches the model") { model.query == "zz" }
        key("\u{1b}", code: 53)
        pump(until: "Esc clears the query and keeps the window") { model.query.isEmpty && window.isVisible }
        key("\u{1b}", code: 53)
        pump(until: "Esc closes the window") { !window.isVisible }
    }

    // MARK: - Helpers

    private static func searchField(in view: NSView?) -> NSSearchField? {
        guard let view else { return nil }
        if let field = view as? NSSearchField { return field }
        for child in view.subviews { if let found = searchField(in: child) { return found } }
        return nil
    }

    private static let keyCodes: [Character: UInt16] = ["s": 1, "o": 31, "u": 32, "n": 45, "d": 2, "z": 6]

    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { return XCTFail("could not make key event") }
            // NSApplication offers a Cmd key-down to the key equivalents (SwiftUI shortcuts) before
            // the window sees it; NSWindow.sendEvent alone skips that stage.
            if type == .keyDown, flags.contains(.command), window.performKeyEquivalent(with: event) { continue }
            window.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func stateSummary() -> String {
        let field = Self.searchField(in: window.contentView)
        return "firstResponder=\(String(describing: window.firstResponder)) isKey=\(window.isKeyWindow) "
            + "appActive=\(NSApp.isActive) toolbar=\(String(describing: window.toolbar)) "
            + "searchFieldFound=\(field != nil) sameField=\(field === originalField) selection=\(String(describing: model?.selection)) "
            + "query=\(model?.query ?? "?")"
    }

    private func pump(seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func pump(until description: String, timeout: TimeInterval = 5, _ condition: () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if !condition() {
            XCTFail("Timed out waiting for \(description). \(stateSummary())", file: file, line: line)
        }
    }
}
