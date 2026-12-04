import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Opening the Settings window, timed many times and split into phases, so a change in open time can be told
/// apart from runner noise and placed in a phase. `SettingsLatencyHarnessTests` reports one cold open per run,
/// which swings by 200 ms between runs on the same commit.
///
/// Uses only `SettingsView(model:)` and `SettingsShellModel(requestedSection:paneDefaults:)`, which v2.4.3 has
/// too, so CI can drop this file into a v2.4.3 checkout and time both builds on the same runner
/// (the `settings_open_ab` dispatch input). Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`).
@MainActor
final class SettingsOpenTimingTests: XCTestCase {
    /// Warm opens timed after the first (cold) one.
    static let warmOpens = 12

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["CLIPPY_UI_HARNESS"] == "1" else {
            throw XCTSkip("Set CLIPPY_UI_HARNESS=1 to drive the settings window")
        }
        // Line buffered, so every PERFMEASURE line reaches the CI log even if the process aborts later.
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func testSettingsOpenPhases() throws {
        var totals: [Double] = []
        var phases: [String: [Double]] = [:]
        var warmSampler: SettingsSampler?
        if Self.samplingEnabled { print("PERFMEASURE settingsopen.sampled 1") }
        for index in 0...Self.warmOpens {
            var coldSampler: SettingsSampler?
            if index == 0 { coldSampler = startSampler(phase: "cold", seconds: 3) }
            if index == 1 { warmSampler = startSampler(phase: "warm", seconds: 20) }
            let sample = openOnce()
            if let coldSampler { finishSampler(coldSampler) }
            let tag = index == 0 ? "cold" : "warm"
            print("PERFMEASURE settingsopen.\(tag).\(index).total \(Self.format(sample.total)) ms "
                + "(build \(Self.format(sample.build)), front \(Self.format(sample.front)), "
                + "layout \(Self.format(sample.layout)), display \(Self.format(sample.display)))")
            guard index > 0 else { continue }
            totals.append(sample.total)
            phases["build", default: []].append(sample.build)
            phases["front", default: []].append(sample.front)
            phases["layout", default: []].append(sample.layout)
            phases["display", default: []].append(sample.display)
        }
        if let warmSampler { finishSampler(warmSampler) }
        print("PERFMEASURE settingsopen.warm.p50 \(Self.format(Self.median(totals))) ms")
        print("PERFMEASURE settingsopen.warm.min \(Self.format(totals.min() ?? 0)) ms")
        for name in ["build", "front", "layout", "display"] {
            print("PERFMEASURE settingsopen.warm.\(name).p50 \(Self.format(Self.median(phases[name] ?? []))) ms")
        }
        fflush(stdout)
        XCTAssertEqual(totals.count, Self.warmOpens)
    }

    /// Each pane's first visit in a fresh Settings window, timed as `SettingsLatencyHarnessTests` times it,
    /// in several windows so each pane gets several samples per run.
    func testSettingsPaneFirstVisits() throws {
        let panes = SettingsPaneSection.all.flatMap(\.panes)
        var perPane: [String: [Double]] = [:]
        for round in 1...Self.paneRounds {
            let model = SettingsShellModel(
                requestedSection: "",
                paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
            model.selection = .general
            let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.makeKeyAndOrderFront(nil)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            pump(0.8)
            for pane in panes {
                print("SETTINGSOPEN visiting \(round) \(pane.rawValue)")
                fflush(stdout)
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let elapsed = Self.milliseconds(since: start)
                perPane[pane.rawValue, default: []].append(elapsed)
                print("PERFMEASURE settingsopen.panevisit.\(round).\(pane.rawValue) \(Self.format(elapsed)) ms")
                fflush(stdout)
                pump(0.15)
            }
            window.orderOut(nil)
            window.contentView = nil
            pump(0.4)
        }
        for pane in panes {
            let values = perPane[pane.rawValue] ?? []
            print("PERFMEASURE settingsopen.panefirst.\(pane.rawValue).p50 \(Self.format(Self.median(values))) ms "
                + "(\(values.map(Self.format).joined(separator: " ")))")
        }
        XCTAssertEqual(perPane.count, panes.count)
    }

    /// Fresh windows per run in `testSettingsPaneFirstVisits`.
    static let paneRounds = 4

    private struct Sample {
        var build = 0.0, front = 0.0, layout = 0.0, display = 0.0
        var total: Double { build + front + layout + display }
    }

    /// One open on a fresh window and model (General selected), the same calls the harness times, then a close
    /// and a settle so the next open does not overlap this one's deferred work.
    private func openOnce() -> Sample {
        let model = SettingsShellModel(
            requestedSection: "",
            paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
        model.selection = .general
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var sample = Sample()
        var start = ContinuousClock.now
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        sample.build = Self.milliseconds(since: start)
        start = ContinuousClock.now
        window.makeKeyAndOrderFront(nil)
        sample.front = Self.milliseconds(since: start)
        start = ContinuousClock.now
        window.contentView?.layoutSubtreeIfNeeded()
        sample.layout = Self.milliseconds(since: start)
        start = ContinuousClock.now
        window.displayIfNeeded()
        sample.display = Self.milliseconds(since: start)
        pump(0.8)
        window.orderOut(nil)
        window.contentView = nil
        pump(0.4)
        return sample
    }

    /// One `/usr/bin/sample` run attached to this process.
    private final class SettingsSampler {
        let phase: String
        let seconds: Int
        let path: String
        let process = Process()
        init(phase: String, seconds: Int, path: String) {
            self.phase = phase
            self.seconds = seconds
            self.path = path
        }
    }

    private static var samplingEnabled: Bool {
        ProcessInfo.processInfo.environment["CLIPPY_SETTINGS_SAMPLE"] == "1"
    }

    /// With `CLIPPY_SETTINGS_SAMPLE=1`, starts `sample` on this process for `seconds` and waits for it to attach.
    /// Never fails the test: any problem only means no SAMPLE lines.
    private func startSampler(phase: String, seconds: Int) -> SettingsSampler? {
        guard Self.samplingEnabled else { return nil }
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("clippy-settings-sample-\(phase).txt")
        try? FileManager.default.removeItem(atPath: path)
        let sampler = SettingsSampler(phase: phase, seconds: seconds, path: path)
        let pid = ProcessInfo.processInfo.processIdentifier
        sampler.process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sampler.process.arguments = ["\(pid)", "\(seconds)", "1", "-mayDie", "-file", path]
        sampler.process.standardOutput = FileHandle.nullDevice
        sampler.process.standardError = FileHandle.nullDevice
        do {
            try sampler.process.run()
        } catch {
            print("SAMPLE \(phase) missing")
            fflush(stdout)
            return nil
        }
        pump(1.5)
        return sampler
    }

    /// Waits for `sample` to exit, then prints its "Sort by top of stack" summary, each line prefixed `SAMPLE <phase> `.
    private func finishSampler(_ sampler: SettingsSampler) {
        let deadline = Date().addingTimeInterval(TimeInterval(sampler.seconds + 15))
        while sampler.process.isRunning && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        if sampler.process.isRunning { sampler.process.terminate() }
        if let data = FileManager.default.contents(atPath: sampler.path) {
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
            // Call-graph lines in this app's own code, with their sample counts, so time can be tied to a view.
            // SwiftPM links the app module into the test bundle, so its frames read "(in ClippyPackageTests)".
            let own = lines.filter {
                $0.contains("(in Clippy") && !$0.contains("XCTest") && !$0.contains("SettingsOpenTimingTests")
            }
            for line in own.prefix(150) {
                print("SAMPLE \(sampler.phase) graph \(line.trimmingCharacters(in: .whitespaces))")
            }
            if sampler.phase == "cold" {
                if let full = Self.mainThreadGraph(lines) {
                    for line in full.prefix(2500) { print("SAMPLE cold full \(line)") }
                    if full.count > 2500 { print("SAMPLE cold full truncated") }
                } else {
                    print("SAMPLE cold full missing")
                }
            }
            if let start = lines.firstIndex(where: { $0.contains("Sort by top of stack") }) {
                for line in lines[start...].prefix(80) { print("SAMPLE \(sampler.phase) \(line)") }
            } else {
                print("SAMPLE \(sampler.phase) missing")
            }
        } else {
            print("SAMPLE \(sampler.phase) missing")
        }
        fflush(stdout)
    }

    /// The main thread's call-graph lines from a `sample` report with a sample count of 3 or more, indentation kept.
    /// Returns nil when the report has no call graph or no thread block can be identified as the main thread.
    /// `sample` labels a thread with its dispatch queue only while the thread is draining that queue, so the main
    /// thread's header is often a bare `NNNN Thread_NNNNN`. The block is therefore chosen by content: the one holding a
    /// `SettingsOpenTimingTests` frame (this test runs on the main thread), else the one whose header names
    /// `com.apple.main-thread`.
    private static func mainThreadGraph(_ lines: [String]) -> [String]? {
        guard let graph = lines.firstIndex(where: { $0.contains("Call graph:") }) else { return nil }
        var blocks: [[String]] = []
        for line in lines[(graph + 1)...] {
            if line.contains("Total number in stack") { break }
            let bare = String(line.drop(while: { $0 == " " }))
            if bare.range(of: "^\\d+ Thread_", options: .regularExpression) != nil {
                blocks.append([line])
            } else if !blocks.isEmpty {
                blocks[blocks.count - 1].append(line)
            }
        }
        guard let main = blocks.first(where: { $0.contains(where: { $0.contains("SettingsOpenTimingTests") }) })
            ?? blocks.first(where: { $0[0].contains("com.apple.main-thread") })
        else { return nil }
        return main.filter { line in
            let digits = line.drop(while: { " +!:|".contains($0) }).prefix(while: { $0.isASCII && $0.isNumber })
            return Int(digits).map { $0 >= 3 } ?? false
        }
    }

    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    private static func format(_ value: Double) -> String { String(format: "%.1f", value) }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}
