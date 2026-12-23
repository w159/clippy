import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Input-to-screen latency of the panel, one sample per user action, printed as `PERFMEASURE` lines with
/// p50, p95 and max. Each sample is the synchronous cost of the action itself plus the SwiftUI update it
/// causes: send the event, run one pass of the main run loop (where SwiftUI applies observation changes),
/// then force layout and drawing. Nothing is pumped for a fixed time, so no wait is subtracted.
/// Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`).
extension PanelHarnessTests {
    static let latencyClipCount = 5_000

    /// Words spread over the seeded clips so a query narrows the list the way a real history does.
    private static let latencyWords = ["invoice", "meeting", "swift", "lunch", "deploy", "budget", "review",
                                       "travel", "design", "contract", "server", "report"]
    private static let latencyApps: [(name: String, bundle: String)] = [
        ("Safari", "com.apple.Safari"), ("Xcode", "com.apple.dt.Xcode"), ("Mail", "com.apple.mail"),
        ("Visual Studio Code", "com.microsoft.VSCode"), ("Notes", "com.apple.Notes"), ("Slack", "com.tinyspeck.slackmacgap"),
    ]

    func latencySeededStore() throws -> ClipStore {
        let db = try makeTestDatabase(self)
        let now = Date()
        try db.dbQueue.write { conn in
            for index in 0..<Self.latencyClipCount {
                let word = Self.latencyWords[index % Self.latencyWords.count]
                let other = Self.latencyWords[(index / 7) % Self.latencyWords.count]
                let app = Self.latencyApps[index % Self.latencyApps.count]
                var clip = makeTextClip("Clip \(index): \(word) notes about the \(other) plan, item \(index * 37 % 1000)",
                                        createdAt: now.addingTimeInterval(-Double(index) * 30))
                clip.sourceAppName = app.name
                clip.sourceAppBundleID = app.bundle
                try clip.insert(conn)
            }
        }
        return ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyLatency-\(UUID())")))
    }

    private func latencyPanelView(_ store: ClipStore) -> some View {
        ClipListView(
            store: store,
            onPaste: { _, _ in }, onPasteMany: { _, _, _ in }, onPasteFile: { _, _ in }, onPrimary: { _ in },
            onSendKeystrokes: { _ in }, onEdit: { _ in }, onClose: {}, onOpenSettings: {}
        ).clippyDesignSystem()
    }

    /// Milliseconds for `action` plus the update it triggers, drawn to the window.
    func latencySample(in window: NSWindow, _ action: () -> Void) -> Double {
        let start = ContinuousClock.now
        action()
        RunLoop.main.run(mode: .default, before: Date())
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    /// Sends a key down and up with no run loop pumping (unlike `press`, which waits 10 ms).
    func latencyKey(_ key: HarnessKey, flags: NSEvent.ModifierFlags = []) {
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

    /// Prints p50, p95 and max of `samples` under `key` and returns the p95.
    @discardableResult
    func latencyReport(_ key: String, _ samples: [Double]) -> Double {
        guard !samples.isEmpty else {
            print("PERFMEASURE \(key).count 0 samples")
            return 0
        }
        let sorted = samples.sorted()
        func percentile(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))] }
        let p95 = percentile(0.95)
        print("PERFMEASURE \(key).p50 \(String(format: "%.1f", percentile(0.5))) ms")
        print("PERFMEASURE \(key).p95 \(String(format: "%.1f", p95)) ms")
        print("PERFMEASURE \(key).max \(String(format: "%.1f", sorted.last ?? 0)) ms")
        print("PERFMEASURE \(key).count \(sorted.count) samples")
        return p95
    }

    func openLatencyPanel() throws {
        store = try latencySeededStore()
        pump(until: "clips loaded") { !self.store.clips.isEmpty }
        show(latencyPanelView(store), size: Self.defaultPanelSize, appearance: .aqua, panelChrome: true)
        pump(until: "first row laid out") {
            ["row.comfortable", "row.compact", "row.tile"].contains { LayoutProbe.shared.frames[$0] != nil }
        }
        pump(until: "search field focused") { self.window.firstResponder is NSTextView }
        pump(seconds: 0.5)
    }

    /// Down Arrow through the history, one sample per press, past the first loaded page so paging is included.
    func testLatencyArrowThroughHistory() throws {
        try openLatencyPanel()
        let loaded = store.clips.count
        let presses = min(Self.latencyClipCount - 1, loaded + 100)
        var samples: [Double] = []
        samples.reserveCapacity(presses)
        for _ in 0..<presses {
            samples.append(latencySample(in: window) { latencyKey(.downArrow) })
        }
        print("PERFMEASURE arrow.rowsloaded \(loaded) rows")
        print("PERFMEASURE arrow.rowsafter \(store.clips.count) rows")
        latencyReport("arrow", samples)
        // The whole cost of a held key per press: a cost that lands on only some presses shows here, not in p50.
        print("PERFMEASURE arrow.mean \(String(format: "%.1f", samples.reduce(0, +) / Double(samples.count))) ms")
        let slow = samples.filter { $0 > 16.7 }.count
        print("PERFMEASURE arrow.over16ms \(slow) presses")
    }

    /// Separate presses, 150 ms apart: each one shows its clip in the inspector, so this is the cost of one press
    /// with everything it changes on screen.
    func testLatencyArrowSeparatePresses() throws {
        try openLatencyPanel()
        for _ in 0..<20 { _ = latencySample(in: window) { latencyKey(.downArrow) } }
        var samples: [Double] = []
        for _ in 0..<60 {
            pump(seconds: 0.15)
            samples.append(latencySample(in: window) { latencyKey(.downArrow) })
        }
        latencyReport("arrow.separate", samples)
        print("PERFMEASURE arrow.separate.mean \(String(format: "%.1f", samples.reduce(0, +) / Double(samples.count))) ms")
    }

    /// The same walk with the inspector switched off: what the list alone costs.
    func testLatencyArrowWithoutInspector() throws {
        let wasOn = PreviewColumnSetting.shared.isEnabled
        PreviewColumnPreferences.setEnabled(false)
        PreviewColumnSetting.shared.refresh()
        defer {
            PreviewColumnPreferences.setEnabled(wasOn)
            PreviewColumnSetting.shared.refresh()
        }
        try openLatencyPanel()
        var samples: [Double] = []
        for _ in 0..<200 { samples.append(latencySample(in: window) { latencyKey(.downArrow) }) }
        latencyReport("arrow.listonly", samples)
    }

    /// Types a query one key at a time (one sample per keystroke), then times how long the results take to arrive.
    func testLatencySearchTyping() throws {
        try openLatencyPanel()
        let query = "budget"
        var samples: [Double] = []
        for character in query {
            samples.append(latencySample(in: window) { latencyKey(.letter(character)) })
        }
        latencyReport("typing", samples)

        let resultsStart = ContinuousClock.now
        pump(until: "results for the query", timeout: 10) {
            self.store.completedQuery == query && !self.store.hasPendingSearch
        }
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let parts = (ContinuousClock.now - resultsStart).components
        let waited = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        print("PERFMEASURE search.results.ms \(String(format: "%.1f", waited)) ms")
        print("PERFMEASURE search.results.count \(store.clips.count) clips")
        XCTAssertFalse(store.clips.isEmpty, "a word in 1 of 12 clips must find matches")
        XCTAssertTrue(store.clips.allSatisfy { $0.contentText.localizedCaseInsensitiveContains(query) },
                      "every result must contain the query")

        // Arrow through the results too: the filtered list must be as quick as the full one.
        var resultSamples: [Double] = []
        for _ in 0..<min(60, max(0, store.clips.count - 1)) {
            resultSamples.append(latencySample(in: window) { latencyKey(.downArrow) })
        }
        latencyReport("arrow.results", resultSamples)

        // Deleting the query brings the whole history back.
        var clearSamples: [Double] = []
        for _ in query {
            clearSamples.append(latencySample(in: window) { latencyKey(.delete) })
        }
        latencyReport("typing.delete", clearSamples)
        pump(until: "full history back", timeout: 10) { self.store.completedQuery.isEmpty && !self.store.hasPendingSearch }
    }
}

/// Settings pane switches, one sample per pane, on the real `SettingsView`.
@MainActor
final class SettingsLatencyHarnessTests: XCTestCase {
    private var window: NSWindow?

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

    func testLatencySettingsPaneSwitches() throws {
        let model = SettingsShellModel(
            requestedSection: "",
            paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
        model.selection = .general
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let openStart = ContinuousClock.now
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        print("PERFMEASURE settings.open.ms \(String(format: "%.1f", Self.milliseconds(since: openStart))) ms")
        self.window = window
        let settle = Date().addingTimeInterval(0.8)
        while Date() < settle { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

        let panes = SettingsPaneSection.all.flatMap(\.panes)
        var samples: [Double] = []
        // Twice round: the first visit builds each pane, the second shows the cost of coming back to it.
        for round in 0..<2 {
            for pane in panes {
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let elapsed = Self.milliseconds(since: start)
                samples.append(elapsed)
                print("PERFMEASURE settings.pane.\(round == 0 ? "first" : "again").\(pane.rawValue) \(String(format: "%.1f", elapsed)) ms")
            }
        }
        let sorted = samples.sorted()
        print("PERFMEASURE settings.pane.p50 \(String(format: "%.1f", sorted[sorted.count / 2])) ms")
        print("PERFMEASURE settings.pane.max \(String(format: "%.1f", sorted.last ?? 0)) ms")
        XCTAssertEqual(model.selection, panes.last)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}
