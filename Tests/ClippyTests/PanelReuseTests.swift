import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// The panel builds its SwiftUI tree once and reuses it across show/hide. These tests pin that reuse and
/// that everything a fresh view used to reset is reset on the next show.
/// The window tests need a window server, so they run only with `CLIPPY_UI_HARNESS=1` like the rest of the harness.
@MainActor
final class PanelReuseTests: XCTestCase {
    private var controller: PanelController?
    private var store: ClipStore?

    override func tearDown() async throws {
        controller?.hide()
        controller = nil
        store = nil
    }

    // MARK: - No window needed

    func testBeginPostsOneNotificationAndCountsGenerations() {
        let center = NotificationCenter()
        var received = 0
        let token = center.addObserver(forName: .clippyPanelPresentationBegan, object: nil, queue: nil) { _ in
            received += 1
        }
        defer { center.removeObserver(token) }
        let presentation = PanelPresentation()
        presentation.begin(center: center)
        presentation.begin(center: center)
        XCTAssertEqual(received, 2)
        XCTAssertEqual(presentation.generation, 2)
        XCTAssertEqual(presentation.resetCount, 0, "only a list that resets itself records a reset")
    }

    func testRecordResetKeepsBeforeAndAfter() {
        let presentation = PanelPresentation()
        let before = PanelResetSnapshot(showsHistory: false, paletteVisible: true, filtersExpanded: true,
                                        cursorIndex: 3, deletionPromptOpen: true, query: "abc")
        let after = PanelResetSnapshot(showsHistory: true, paletteVisible: false, filtersExpanded: false,
                                       cursorIndex: 0, deletionPromptOpen: false, query: "")
        presentation.recordReset(before: before, after: after)
        XCTAssertEqual(presentation.resetCount, 1)
        XCTAssertEqual(presentation.lastReset?.before, before)
        XCTAssertEqual(presentation.lastReset?.after, after)
    }

    // MARK: - Real panel

    func testTwoShowsReuseTheSameHostingView() throws {
        let controller = try makeController()
        controller.show()
        let first = try XCTUnwrap(controller.clipListHosting, "the first show builds the clip list hosting view")
        XCTAssertTrue(controller.panel?.contentView === first)
        pump(seconds: 0.3)

        controller.hide()
        controller.show()
        pump(seconds: 0.3)
        let second = try XCTUnwrap(controller.clipListHosting)
        XCTAssertTrue(first === second, "a later show must not build a new hosting view")
        XCTAssertTrue(controller.panel?.contentView === second)
    }

    func testStateSetBeforeHideIsResetOnTheNextShow() throws {
        let controller = try makeController()
        let store = try XCTUnwrap(self.store)
        controller.show()
        pump(until: "list mounted") { PanelPresentation.shared.generation > 0 && !store.clips.isEmpty }
        pump(seconds: 0.5)

        // Query text, cursor row and an open overlay (the command palette) before hiding.
        store.query = "Clip"
        pump(seconds: 0.5)
        send(.downArrow, to: controller)
        pump(seconds: 0.2)
        PanelLaunchRequest.shared.post(.palette)
        pump(seconds: 0.5)

        let resetsBefore = PanelPresentation.shared.resetCount
        controller.hide()
        XCTAssertEqual(store.query, "", "hide() clears the search off the open path")
        controller.show()
        pump(until: "list reset") { PanelPresentation.shared.resetCount > resetsBefore }

        XCTAssertEqual(store.query, "", "search text is cleared on show")
        let reset = try XCTUnwrap(PanelPresentation.shared.lastReset)
        XCTAssertTrue(reset.before.paletteVisible, "the palette was open before the reset")
        XCTAssertGreaterThan(reset.before.cursorIndex, 0, "the cursor had moved off the top row")
        XCTAssertFalse(reset.after.paletteVisible, "the overlay is closed on show")
        XCTAssertEqual(reset.after.cursorIndex, 0, "the cursor is back on the top row")
        XCTAssertTrue(reset.after.showsHistory)
        XCTAssertFalse(reset.after.filtersExpanded)
        XCTAssertFalse(reset.after.deletionPromptOpen)
        XCTAssertEqual(reset.after.query, "")
    }

    // MARK: - Helpers

    private func makeController() throws -> PanelController {
        guard ProcessInfo.processInfo.environment["CLIPPY_UI_HARNESS"] == "1" else {
            throw XCTSkip("Set CLIPPY_UI_HARNESS=1 to drive the panel in a real window")
        }
        NSApplication.shared.setActivationPolicy(.regular)
        let db = try makeTestDatabase(self)
        try db.dbQueue.write { conn in
            for index in 0..<8 {
                var clip = makeTextClip("Clip \(index) reuse text", createdAt: Date().addingTimeInterval(-Double(index) * 30))
                try clip.insert(conn)
            }
        }
        let store = ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyReuse-\(UUID())")))
        pump(until: "clips loaded") { !store.clips.isEmpty }
        let controller = PanelController(store: store)
        self.store = store
        self.controller = controller
        return controller
    }

    private func send(_ key: HarnessKey, to controller: PanelController) {
        guard let window = controller.panel else { return XCTFail("no panel") }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: key.implicitFlags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key.characters, charactersIgnoringModifiers: key.characters,
                isARepeat: false, keyCode: key.code)
            else { return XCTFail("could not make a key event") }
            window.sendEvent(event)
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
}
