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

    /// Clips to seed; the keystroke measurement raises it above `clipCount`.
    private var seedCount = ClipListCursorRenderTests.clipCount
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
        for index in 0..<seedCount {
            var clip = makeTextClip("Cursor render clip number \(index)", createdAt: base.addingTimeInterval(Double(index) * 60))
            try db.saveCapturedClip(&clip, cap: max(1000, seedCount))
        }
        return ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyCursorRender-\(UUID())")))
    }

    private func openPanel() throws {
        // The probe counters are process-wide statics: start from zero so `settleListRender` sees only this panel's builds.
        ClipListRenderProbe.reset()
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
        // The window loads incrementally: wait for all of it, or a late load pulse lands inside the measurement.
        pump(until: "clips loaded") {
            self.store.clips.count >= min(self.seedCount, self.store.displayLimit)
        }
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

    // MARK: - Keystroke render measurement

    /// Same timing as `PanelHarnessTests.latencySample`: the action, one run loop pass, layout and draw.
    private func keystrokeSample(_ action: () -> Void) -> Double {
        let start = ContinuousClock.now
        action()
        RunLoop.main.run(mode: .default, before: Date())
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    /// One `PERFMEASURE render.<phase>.<name> <n> runs` line per counter.
    private func printRenderCounts(_ phase: String, variant: String) {
        let probe = ClipListRenderProbe.self
        let counts: [(String, Int)] = [
            ("parent", probe.parentBodyCount),
            ("searchBar", probe.searchBarCount),
            ("searchField", probe.searchFieldCount),
            ("filterRow", probe.filterRowCount),
            ("listBuilder", probe.listBuilderCount),
            ("rows", probe.rowBodyCounts.values.reduce(0, +)),
            ("rowIDs", probe.rowBodyCounts.count),
            ("gates", probe.gateBodyCounts.values.reduce(0, +)),
            ("decorations", probe.decorationBodyCounts.values.reduce(0, +)),
            ("footer", probe.footerCount),
            ("sidebar", probe.sidebarBodyCount),
            ("sidebarCountsBuild", probe.sidebarCountsBuildCount),
            ("preview", probe.previewBodyCount),
            ("parse", probe.parseCount),
            ("categoryFilter", probe.categoryFilterRunCount),
            ("visibleClipsCalls", probe.visibleClipsCallCount),
            ("visibleClipsRecompute", probe.visibleClipsRecomputeCount),
            ("gateEqualsCalls", probe.gateEqualsCalls),
            ("gateEqualsFalse", probe.gateEqualsFalse),
            ("gateInits", probe.gateInits),
        ]
        for (name, value) in counts {
            print("PERFMEASURE render.\(phase).\(name) \(value) runs [\(variant)]")
        }
    }

    /// Forces layout until the list has been built and its rows have drawn at least once, so the first layout of the
    /// panel (the `GeometryReader` content, `ListBuildGate.init`, the first row bodies) lands before the keystroke
    /// window and is not mistaken for a keystroke. Relies on `openPanel` having reset the probe before hosting, so a
    /// build that already happened during the load still counts. Returns false (after `XCTFail`) if it never settles.
    private func settleListRender(variant: String, timeout: TimeInterval = 10) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        func built() -> Bool {
            ClipListRenderProbe.gateInits >= 1 && ClipListRenderProbe.rowBodyCounts.values.reduce(0, +) > 0
        }
        while !built(), Date() < end {
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard built() else {
            XCTFail("the list never built and drew a row before the keystroke phase [\(variant)]: gateInits \(ClipListRenderProbe.gateInits), listBuilder \(ClipListRenderProbe.listBuilderCount), rows \(ClipListRenderProbe.rowBodyCounts.values.reduce(0, +))")
            return false
        }
        // Let the layout the first build triggers (row sizes, scroll position) finish before measuring.
        pump(seconds: 0.5)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pump(seconds: 0.3)
        return true
    }

    /// What one letter typed into the search field re-renders, measured with the counters in `ClipListRenderProbe`.
    /// Prints the counts right after the key (the 180 ms search debounce has not fired) and again once the search
    /// has published. A key that has not changed the results must not re-run the panel body, the list builder or
    /// any row, and parses the query at most once; the publish re-runs the panel body at most once.
    private func measureOneKeystroke(clips: Int) throws {
        seedCount = clips
        try openPanel()
        let variant = "\(clips) clips"
        XCTAssertTrue(window.firstResponder is NSTextView, "the search field must have focus")
        guard settleListRender(variant: variant) else { return }
        ClipListRenderProbe.reset()
        print("PRINTCHANGES begin keystroke [\(variant)]")
        let ms = keystrokeSample { press(.letter("b")) }
        print("PRINTCHANGES end keystroke [\(variant)]")
        XCTAssertEqual(store.query, "b", "the key must reach the search field")
        print("PERFMEASURE render.keystroke.ms \(String(format: "%.1f", ms)) ms [\(variant)]")
        printRenderCounts("keystroke", variant: variant)
        // Old CI counts (run 47052898841, commit 484c322, 300 clips): parent 3, listBuilder 3, rows 61, parse 19,
        // visibleClips recompute 2. The live text is read only by the search-bar hosts; the list follows `completedQuery`.
        XCTAssertEqual(ClipListRenderProbe.parentBodyCount, 0, "a keystroke that has not changed the results must not re-run ClipListView.body (was 3)")
        XCTAssertEqual(ClipListRenderProbe.listBuilderCount, 0, "a keystroke that has not changed the results must not re-run the list builder (was 3)")
        XCTAssertEqual(ClipListRenderProbe.rowBodyCounts.values.reduce(0, +), 0,
                       "a keystroke that has not changed the results must not re-run any row (was 61): \(ClipListRenderProbe.rowBodyCounts.count) rows ran")
        XCTAssertLessThanOrEqual(ClipListRenderProbe.parseCount, 1, "one keystroke parses the query at most once (was 19)")
        XCTAssertEqual(ClipListRenderProbe.visibleClipsRecomputeCount, 0, "the visible list is not recomputed for a keystroke (was 2)")

        // The debounced search lands: the same wait as testLatencySearchTyping.
        ClipListRenderProbe.reset()
        print("PRINTCHANGES begin publish [\(variant)]")
        let waitStart = ContinuousClock.now
        pump(until: "results for the query", timeout: 10) {
            self.store.completedQuery == "b" && !self.store.hasPendingSearch
        }
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        print("PRINTCHANGES end publish [\(variant)]")
        let parts = (ContinuousClock.now - waitStart).components
        print("PERFMEASURE render.publish.ms \(String(format: "%.1f", Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15)) ms [\(variant)]")
        printRenderCounts("publish", variant: variant)
        // Old CI count (same run): parent 1. `clips` and `completedQuery` change in one main-queue block, so one pass.
        XCTAssertLessThanOrEqual(ClipListRenderProbe.parentBodyCount, 1, "the result publish re-runs ClipListView.body at most once (was 1)")
        // The publish lands the new order and the date headers drop out (History search shows one unsectioned list). The rows
        // keep their identity through that, so a row body runs about once per visible row, and no decoration re-runs.
        // 74fdda6 values (run 47058955118): rows 37, decorations 12. Before 74fdda6 (run 47052898841): rows 12-25, decorations 0.
        XCTAssertLessThanOrEqual(ClipListRenderProbe.rowBodyCounts.values.reduce(0, +), 25,
                                 "the result publish re-runs at most one row body per visible row (was 37 at 74fdda6, 12-25 before)")
        XCTAssertEqual(ClipListRenderProbe.decorationBodyCounts.values.reduce(0, +), 0,
                       "the result publish re-creates no row decoration (was 12 at 74fdda6, 0 before): \(ClipListRenderProbe.decorationBodyCounts.count) rows")
    }

    func testOneSearchKeystrokeRenderCounts() throws {
        try measureOneKeystroke(clips: 300)
    }

    func testOneSearchKeystrokeRenderCounts2000() throws {
        try measureOneKeystroke(clips: 2000)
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
        // 3.0 re-ran both rows and rebuilt the inspector's glass buttons on every press.
        XCTAssertEqual(ClipListRenderProbe.rowBodyCounts.values.reduce(0, +), 0,
                       "selection is drawn by the row's small views, so a cursor move re-runs no row body")
        XCTAssertEqual(ClipListRenderProbe.inspectorBarCount, 0,
                       "moving between two text clips leaves the inspector's buttons alone")
    }

    /// The selection must still be drawn now that the row body does not read it: the row the cursor lands on
    /// changes on screen, and changes back when the cursor leaves.
    func testCursorMoveRedrawsTheSelectionOfBothRows() throws {
        try openPanel()
        pressAndSettle(.downArrow)
        let before = try listPixels()
        pressAndSettle(.downArrow)
        XCTAssertNotEqual(before, try listPixels(), "moving the cursor must redraw the list")
        pressAndSettle(.upArrow)
        XCTAssertEqual(before, try listPixels(), "moving back must draw the same selection again")
    }

    /// The drawn pixels of the clip list (`list.column`), read from the panel's own view.
    private func listPixels() throws -> Data {
        let view = try XCTUnwrap(window.contentView)
        let list = try XCTUnwrap(LayoutProbe.shared.frames["list.column"], "no list frame recorded")
        // Probe frames count from the top, as a flipped view does.
        let rect = view.isFlipped ? list : NSRect(x: list.minX, y: view.bounds.height - list.maxY, width: list.width, height: list.height)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: rep)
        return try XCTUnwrap(rep.tiffRepresentation)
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
