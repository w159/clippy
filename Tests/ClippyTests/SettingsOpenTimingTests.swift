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
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func testSettingsOpenPhases() throws {
        var totals: [Double] = []
        var phases: [String: [Double]] = [:]
        for index in 0...Self.warmOpens {
            let sample = openOnce()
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
        print("PERFMEASURE settingsopen.warm.p50 \(Self.format(Self.median(totals))) ms")
        print("PERFMEASURE settingsopen.warm.min \(Self.format(totals.min() ?? 0)) ms")
        for name in ["build", "front", "layout", "display"] {
            print("PERFMEASURE settingsopen.warm.\(name).p50 \(Self.format(Self.median(phases[name] ?? []))) ms")
        }
        XCTAssertEqual(totals.count, Self.warmOpens)
    }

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
