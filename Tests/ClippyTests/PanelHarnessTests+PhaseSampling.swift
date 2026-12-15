import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Sampled phases: each test runs one user-visible phase under `/usr/bin/sample`, so the next CI run attributes
/// the time. Lines are tagged by phase: `SAMPLE[panel-open]`, `SAMPLE[settings]`, `SAMPLE[typing]` (and
/// `SAMPLETOP[...]`), next to the usual `PERFMEASURE` totals. The phases run under the harness gate
/// (`CLIPPY_UI_HARNESS=1`); the sampler attaches only with `CLIPPY_PERF_SAMPLE=1`.

/// Upper bound for a phase sampler (seconds). The sampler is interrupted when the phase ends, so this only has to
/// be longer than the slowest phase.
private let phaseSampleCap = 100

/// The phases always run and report their `PERFMEASURE` timings; only the `/usr/bin/sample` attach is opt-in.
private var perfSamplingEnabled: Bool {
    ProcessInfo.processInfo.environment["CLIPPY_PERF_SAMPLE"] == "1"
}

private func phaseSamplePath(_ phase: String) -> String {
    (NSTemporaryDirectory() as NSString).appendingPathComponent("clippy-\(phase)-sample.txt")
}

/// Starts the phase sampler; `perfStartSampler` returns only once `sample` has attached, so the phase that follows is
/// what gets sampled.
private func startPhaseSampler(_ phase: String, seconds: Int = phaseSampleCap) -> PerfSampler? {
    guard perfSamplingEnabled else { return nil }
    return perfStartSampler(outputPath: phaseSamplePath(phase), seconds: seconds)
}

/// Prints the phase wall time, then stops the sampler and prints its tagged call tree.
private func finishPhaseSampler(_ sampler: PerfSampler?, phase: String, since start: ContinuousClock.Instant,
                                stopEarly: Bool = true) {
    perfReport("\(phase).sampled.ms", perfMilliseconds(since: start), "ms")
    guard perfSamplingEnabled else { return }
    perfFinishSampler(sampler, outputPath: phaseSamplePath(phase), phase: phase, stopEarly: stopEarly)
}

extension PanelHarnessTests {
    /// The real `PanelController` shown and hidden ten times (what a user does with the hotkey), sampled across the
    /// whole loop. Each open is timed from `show()` to laid out and drawn; the first also to its first row.
    func testSampledPanelOpenClose() throws {
        store = try latencySeededStore()
        pump(until: "clips loaded") { !self.store.clips.isEmpty }
        let controller = PanelController(store: store)

        let phase = "panel-open"
        let sampler = startPhaseSampler(phase)
        let phaseStart = ContinuousClock.now
        var samples: [Double] = []
        for round in 0..<10 {
            LayoutProbe.shared.reset()
            let start = ContinuousClock.now
            controller.show()
            RunLoop.main.run(mode: .default, before: Date())
            let panel = controller.panel
            panel?.contentView?.layoutSubtreeIfNeeded()
            panel?.displayIfNeeded()
            samples.append(perfMilliseconds(since: start))
            window = panel
            if round == 0 {
                pump(until: "first row laid out", timeout: 10) {
                    ["row.comfortable", "row.compact", "row.tile"].contains { LayoutProbe.shared.frames[$0] != nil }
                }
                perfReport("panel.open10.firstrow.ms", perfMilliseconds(since: start), "ms")
            }
            pump(seconds: 0.15)
            controller.hide()
            pump(seconds: 0.15)
        }
        finishPhaseSampler(sampler, phase: phase, since: phaseStart)

        latencyReport("panel.open10", samples)
        XCTAssertEqual(samples.count, 10)
        XCTAssertFalse(controller.isVisible)
    }

    /// Types "budget" then deletes it, three times, sampled across the keys, the wait for results and the clear.
    func testSampledSearchTypingAndDelete() throws {
        try openLatencyPanel()
        let query = "budget"

        let phase = "typing"
        let sampler = startPhaseSampler(phase)
        let phaseStart = ContinuousClock.now
        var typed: [Double] = []
        var results: [Double] = []
        var deleted: [Double] = []
        for _ in 0..<3 {
            for character in query {
                typed.append(latencySample(in: window) { latencyKey(.letter(character)) })
            }
            let resultsStart = ContinuousClock.now
            pump(until: "results for the query", timeout: 10) {
                self.store.completedQuery == query && !self.store.hasPendingSearch
            }
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            results.append(perfMilliseconds(since: resultsStart))
            XCTAssertFalse(store.clips.isEmpty, "a word in 1 of 12 clips must find matches")

            for _ in query {
                deleted.append(latencySample(in: window) { latencyKey(.delete) })
            }
            pump(until: "full history back", timeout: 10) {
                self.store.completedQuery.isEmpty && !self.store.hasPendingSearch
            }
        }
        finishPhaseSampler(sampler, phase: phase, since: phaseStart)

        latencyReport("typing.sampled", typed)
        latencyReport("search.sampled.results", results)
        latencyReport("typing.sampled.delete", deleted)
        XCTAssertEqual(typed.count, query.count * 3)
    }
}

extension SettingsLatencyHarnessTests {
    /// Every Settings pane selected in order, twice (first visit, then coming back), on the real `SettingsView`,
    /// sampled across the whole cycle. The window open and settle time are outside the sample.
    func testSampledSettingsPaneCycle() throws {
        let model = SettingsShellModel(
            requestedSection: "",
            paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
        model.selection = .general
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        perfPump(0.8)

        let panes = SettingsPaneSection.all.flatMap(\.panes)
        let phase = "settings"
        let sampler = startPhaseSampler(phase)
        let phaseStart = ContinuousClock.now
        var samples: [Double] = []
        for round in 0..<2 {
            for pane in panes {
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let elapsed = perfMilliseconds(since: start)
                samples.append(elapsed)
                perfReport("settings.cycle.\(round == 0 ? "first" : "again").\(pane.rawValue)", elapsed, "ms")
            }
        }
        finishPhaseSampler(sampler, phase: phase, since: phaseStart)

        perfReport("settings.cycle.sum", samples.reduce(0, +), "ms")
        latencyCycleReport(samples)
        XCTAssertEqual(model.selection, panes.last)
    }

    /// Integrations, Scripts, About and General switched eight times each on a warmed `SettingsView` (every pane
    /// visited once beforehand), sampled across the loop, so the sample shows where the hot switches spend time.
    func testSampledSettingsScriptsAboutSwitches() throws {
        let model = SettingsShellModel(
            requestedSection: "",
            paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
        model.selection = .general
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        perfPump(0.8)

        for pane in SettingsPaneSection.all.flatMap(\.panes) {
            model.selection = pane
            RunLoop.main.run(mode: .default, before: Date())
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        perfPump(0.5)

        let sequence: [SettingsPaneID] = [.integrations, .scripts, .about, .general]
        let phase = "settings-hot"
        let sampler = startPhaseSampler(phase)
        let phaseStart = ContinuousClock.now
        var samples: [SettingsPaneID: [Double]] = [:]
        for _ in 0..<8 {
            for pane in sequence {
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                samples[pane, default: []].append(perfMilliseconds(since: start))
            }
        }
        finishPhaseSampler(sampler, phase: phase, since: phaseStart)

        for pane in sequence {
            let sorted = (samples[pane] ?? []).sorted()
            guard !sorted.isEmpty else { continue }
            perfReport("settings.hot.\(pane.rawValue).p50", sorted[sorted.count / 2], "ms")
        }
        XCTAssertEqual(model.selection, .general)
    }

    private func latencyCycleReport(_ samples: [Double]) {
        guard !samples.isEmpty else { return }
        let sorted = samples.sorted()
        perfReport("settings.cycle.p50", sorted[sorted.count / 2], "ms")
        perfReport("settings.cycle.max", sorted.last ?? 0, "ms")
    }
}

extension PanelHarnessTests {
    /// Down Arrow through 400 rows of the seeded history (the arrow latency test's path), sampled across the whole
    /// loop, so a per-press cost in the list or the inspector shows up by name in `SAMPLE[arrow]`.
    func testSampledArrowThroughHistory() throws {
        try openLatencyPanel()
        let presses = min(Self.latencyClipCount - 1, store.clips.count + 100)
        let phase = "arrow"
        // `sample` ignores the early-stop SIGINT on CI and only starts taking samples a few seconds after it reports
        // attaching, so a fixed walk either ends before sampling starts or leaves `sample` running past its deadline.
        // Instead `sample` gets a fixed 8 s window and the walk keeps going (down to the end, then back up) until it
        // exits by itself and writes its report.
        let sampler = startPhaseSampler(phase, seconds: 8)
        let phaseStart = ContinuousClock.now
        var samples: [Double] = []
        samples.reserveCapacity(presses)
        for _ in 0..<presses {
            samples.append(latencySample(in: window) { latencyKey(.downArrow) })
        }
        if let sampler {
            let walkCap = Date().addingTimeInterval(120)
            var goingUp = true
            while sampler.process.isRunning && Date() < walkCap {
                let key: HarnessKey = goingUp ? .upArrow : .downArrow
                for _ in 0..<presses where sampler.process.isRunning {
                    samples.append(latencySample(in: window) { latencyKey(key) })
                }
                goingUp.toggle()
            }
        }
        finishPhaseSampler(sampler, phase: phase, since: phaseStart, stopEarly: false)
        latencyReport("arrow.sampled", samples)
    }
}
