import AppKit
import XCTest
@testable import Clippy

/// 3.0 features in the real panel: the inspector's smart actions for links and for event text, and the
/// paused-capture footer badge. Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`). Text is
/// checked with Apple's text recognition on the captured window, so these prove what a person sees.
extension PanelHarnessTests {
    private static let trackedLink = "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc123&utm_source=share"
    private static let eventText = """
        Team offsite on March 3, 2027 at 10:00 AM
        1 Infinite Loop, Cupertino, CA 95014
        Questions: (408) 996-1010
        """

    /// Opens the panel and adds the two 3.0 sample clips on top of the standard seed.
    private func openPanelWithSmartActionClips(appearance: NSAppearance.Name) throws {
        try openPanel(appearance: appearance)
        for text in [Self.trackedLink, Self.eventText] {
            var clip = makeTextClip(text)
            try store.database.saveCapturedClip(&clip, cap: 1000)
        }
        pump(until: "3.0 clips loaded") { self.store.clips.count == 10 }
    }

    /// Searches for `query` so its clip is the selected one, then waits for the inspector's actions.
    private func select(_ query: String) {
        clearQuery()
        typeText(query)
        pump(seconds: 1.2)  // search debounce, the inspector's settle delay and detection
    }

    func testSmartActionsInTheInspector() throws {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            try openPanelWithSmartActionClips(appearance: appearance)

            select("youtube")
            screenshot("40-v3-actions-link-\(suffix)")
            if suffix == "light" {
                try skipUnlessVisionWorks()
                assertShown("Open youtube.com")
                assertShown("Copy Link Without Tracking")
                assertShown("watch?v=dQw4w9WgXcQ", "the cleaned link is shown under the action")
            }

            select("offsite")
            screenshot("41-v3-actions-event-\(suffix)")
            if suffix == "light" {
                assertShown("Add to Calendar")
                assertShown("Show in Maps")
                assertShown("Call")
            }

            // A clip with nothing to act on shows no Actions section.
            select("pad thai")
            screenshot("42-v3-no-actions-\(suffix)")
            if suffix == "light" { assertNotShown("Show in Maps") }
            window.orderOut(nil)
        }
    }

    func testPausedCaptureBadge() throws {
        defer { CapturePause.shared.resume() }
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            try openPanel(appearance: appearance)
            CapturePause.shared.pause(.oneHour)
            pump(seconds: 0.5)
            screenshot("43-v3-paused-\(suffix)")
            if suffix == "light" {
                try skipUnlessVisionWorks()
                assertShown("Paused until")
                assertShown("Resume")
            }
            CapturePause.shared.resume()
            pump(seconds: 0.4)
            if suffix == "light" { assertNotShown("Paused until") }
            window.orderOut(nil)
        }
    }
}
