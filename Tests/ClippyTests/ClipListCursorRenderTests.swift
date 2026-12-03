#if DEBUG
import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// A cursor move must invalidate only the old row, the new row, the preview and the footer: not
/// `ClipListView.body`, the list builder or the other rows. Drives the real panel in a real window with real
/// key events and counts renders through `ClipListRenderProbe`. Needs a window server, so it runs only with
/// `CLIPPY_UI_HARNESS=1` (CI sets it on macOS runners; this class is in both harness filters in ci.yml).
@MainActor
final class ClipListCursorRenderTests: XCTestCase {
    private static let clipCount = 50

    private var window: NSWindow!
    private var store: ClipStore!

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["CLIPPY_UI_HARNESS"] == "1" else {
            throw XCTSkip("Set CLIPPY_UI_HARNESS=1 to drive the panel in a real window")
        }
        NSApplication.shared.setActivationPolicy(.regular)
        forceActivate()
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        store = nil
    }

    // MARK: - Fixture (same shape as PanelHarnessTests)

    private func seededStore() throws -> ClipStore {
        let db = try makeTestDatabase(self)
        let base = Date().addingTimeInterval(-3600)
        for index in 0..<Self.clipCount {
            var clip = makeTextClip("Cursor render clip number \(index)", createdAt: base.addingTimeInterval(Double(index) * 60))
            try db.saveCapturedClip(&clip, cap: 1000)
        }
        return ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyCursorRender-\(UUID())")))
    }

    private func openPanel() throws {
        store = try seededStore()
        let view = ClipListView(
            store: store,
            onPaste: { _, _ in }, onPasteMany: { _, _, _ in }, onPasteFile: { _, _ in }, onPrimary: { _ in },
            onSendKeystrokes: { _ in }, onEdit: { _ in }, onClose: {}, onOpenSettings: {}
        ).clippyDesignSystem()
        let size = NSSize(width: 1000, height: 620)
        let content = view.environment(\.appearsActive, true)
        NSApp.appearance = NSAppearance(named: .aqua)
        let panel = PastePanel(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
                               styleMask: PastePanel.chromeStyleMask, backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: .aqua)
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.applyChrome()
        panel.contentView = PanelController.clearHostingView(content)
        window = panel
        makeKeyInActiveApp(panel)
        pump(seconds: 0.5)
        pump(until: "clips loaded") { self.store.clips.count == Self.clipCount }
        pump(until: "search field focused") { self.window.firstResponder is NSTextView }
        pump(seconds: 0.5)
    }

    // MARK: - Run loop and events

    private func forceActivate() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.isActive { _ = NSRunningApplication.current.activate(options: [.activateAllWindows]) }
    }

    private func makeKeyInActiveApp(_ window: NSWindow) {
        forceActivate()
        window.makeKeyAndOrderFront(nil)
        let end = Date().addingTimeInterval(3)
        while !(window.isKeyWindow && NSApp.isActive), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if !NSApp.isActive { forceActivate() }
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
        }
    }

    private func pump(seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func pump(until description: String, timeout: TimeInterval = 5, _ condition: () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if !condition() { XCTFail("Timed out waiting for \(description)", file: file, line: line) }
    }

    private func press(_ key: HarnessKey, flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags.union(key.implicitFlags),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key.characters, charactersIgnoringModifiers: key.characters,
                isARepeat: false, keyCode: key.code)
            else { return XCTFail("could not make a key event for code \(key.code)") }
            window.sendEvent(event)
        }
    }

    /// Sends `key`, lets SwiftUI apply the observation changes, then draws.
    private func pressAndSettle(_ key: HarnessKey, flags: NSEvent.ModifierFlags = []) {
        press(key, flags: flags)
        pump(seconds: 0.3)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    // MARK: - Tests

    func testOneDownArrowRendersOnlyTheOldAndTheNewRow() throws {
        try openPanel()
        // Settle: the first press moves off row 0 and builds the flags the rows read.
        pressAndSettle(.downArrow)
        let ids = store.clips.compactMap(\.id)
        XCTAssertEqual(ids.count, Self.clipCount)
        let oldID = ids[1], newID = ids[2]

        ClipListRenderProbe.reset()
        pressAndSettle(.downArrow)

        XCTAssertEqual(ClipListRenderProbe.parentBodyCount, 0, "a cursor move must not re-run ClipListView.body")
        XCTAssertEqual(ClipListRenderProbe.listBuilderCount, 0, "a cursor move must not re-run the list builder")
        let rebuilt = Set(ClipListRenderProbe.rowBodyCounts.keys)
        XCTAssertTrue(rebuilt.isSubset(of: [oldID, newID]), "rows rebuilt: \(rebuilt.sorted()), expected a subset of \([oldID, newID])")
        let anyBody = anyPerRowBodyIDs()
        XCTAssertTrue(anyBody.isSubset(of: [oldID, newID]), "rows with any per-row body run: \(anyBody.sorted()), expected a subset of \([oldID, newID])")
        XCTAssertLessThanOrEqual(ClipListRenderProbe.previewBodyCount, 1, "the preview host renders once per move (0 when the column is hidden)")
    }

    /// Ids of every row whose row, gate or decoration body ran since the last `reset()`.
    private func anyPerRowBodyIDs() -> Set<Int64> {
        Set(ClipListRenderProbe.rowBodyCounts.keys)
            .union(ClipListRenderProbe.gateBodyCounts.keys)
            .union(ClipListRenderProbe.decorationBodyCounts.keys)
    }

    func testShiftDownArrowRendersAtMostThreeRows() throws {
        try openPanel()
        pressAndSettle(.downArrow)
        let ids = store.clips.compactMap(\.id)
        // The first Shift+Down takes the selection from 0 to 2, which shows the batch bar above the footer
        // (ClipListView.swift panelLayout, CursorCountHost). The bar shrinks the list's frame, so every visible row
        // lays out once: a one-time transition, not a per-press cost. Do it first and measure the steady state.
        pressAndSettle(.downArrow, flags: [.shift])
        // Cursor is now on ids[2]; the second Shift+Down extends to ids[3]. Flags change on those two.
        let anchorID = ids[2], newID = ids[3]
        ClipListRenderProbe.reset()
        pressAndSettle(.downArrow, flags: [.shift])

        XCTAssertEqual(ClipListRenderProbe.parentBodyCount, 0, "extending the range must not re-run ClipListView.body")
        XCTAssertEqual(ClipListRenderProbe.listBuilderCount, 0, "extending the range must not re-run the list builder")
        XCTAssertLessThanOrEqual(ClipListRenderProbe.rowBodyCounts.count, 3,
                                 "rows rebuilt: \(ClipListRenderProbe.rowBodyCounts.keys.sorted())")
        let anyBody = anyPerRowBodyIDs()
        XCTAssertLessThanOrEqual(anyBody.count, 3, "rows with any per-row body run: \(anyBody.sorted())")
        XCTAssertTrue(anyBody.isSubset(of: [anchorID, newID]),
                      "rows with any per-row body run: \(anyBody.sorted()), expected a subset of the rows whose flags changed \([anchorID, newID])")
    }
}
#endif
