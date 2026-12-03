import AppKit
import Observation
import SwiftUI
import XCTest
@testable import Clippy

/// Pure-logic checks for the settings pane cost fixes: values cached instead of recomputed, panes kept
/// alive after the first visit, and loads that must not run on the main thread.
final class SettingsPaneCostTests: XCTestCase {
    // MARK: - Once-per-process cache

    func testOnceCacheComputesOnceAndReturnsTheSameValue() {
        let cache = OnceCache<[Int]>()
        XCTAssertNil(cache.cached)
        XCTAssertEqual(cache.computeCount, 0)
        var calls = 0
        let first = cache.value { calls += 1; return [1, 2, 3] }
        let second = cache.value { calls += 1; return [9] }
        XCTAssertEqual(first, [1, 2, 3])
        XCTAssertEqual(second, [1, 2, 3], "a later caller gets the first value")
        XCTAssertEqual(calls, 1, "the second call must not recompute")
        XCTAssertEqual(cache.computeCount, 1)
        XCTAssertEqual(cache.cached, [1, 2, 3])
    }

    func testOnceCacheComputesOnceUnderConcurrentCallers() async {
        let cache = OnceCache<Int>()
        let results = await withTaskGroup(of: Int.self) { group -> [Int] in
            for index in 0..<32 {
                group.addTask { cache.value { index } }
            }
            var all: [Int] = []
            for await value in group { all.append(value) }
            return all
        }
        XCTAssertEqual(Set(results).count, 1, "every caller sees one value")
        XCTAssertEqual(cache.computeCount, 1)
    }

    func testOCRLanguageListLoadIsCachedForTheProcess() async {
        let first = await OCRLanguageList.loadSupported()
        let second = await OCRLanguageList.loadSupported()
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)
        XCTAssertEqual(OCRLanguageList.cachedSupported, first, "the cache holds what the load returned")
        XCTAssertEqual(first.map(\.code), first.map(\.code).sorted(), "still sorted and deduplicated")
    }

    // MARK: - Visited-pane bookkeeping

    func testVisitedPanesMountLazilyAndKeepEveryVisitedPane() {
        var visited = SettingsVisitedPanes()
        XCTAssertEqual(visited.mounted(selected: .general), [.general], "only the selected pane before any visit")
        XCTAssertTrue(visited.visit(.general))
        XCTAssertTrue(visited.visit(.history))
        XCTAssertFalse(visited.visit(.history), "a revisit is not a new mount")
        // Switching away keeps the pane mounted; the selected pane is always included.
        XCTAssertEqual(visited.mounted(selected: .capture), [.general, .capture, .history])
        XCTAssertEqual(visited.mounted(selected: .general), [.general, .history])
    }

    func testMountedOrderIsStableRegardlessOfVisitOrder() {
        var forward = SettingsVisitedPanes()
        var backward = SettingsVisitedPanes()
        let panes: [SettingsPaneID] = [.appearance, .capture, .integrations]
        for pane in panes { forward.visit(pane) }
        for pane in panes.reversed() { backward.visit(pane) }
        XCTAssertEqual(forward.mounted(selected: .about), backward.mounted(selected: .about))
        XCTAssertEqual(forward.mounted(selected: .about), [.appearance, .capture, .integrations, .about])
    }

    func testScriptsIsNotRetainedAfterItIsLeft() {
        var visited = SettingsVisitedPanes()
        XCTAssertFalse(SettingsPaneID.scripts.retainsView)
        XCTAssertFalse(visited.visit(.scripts))
        XCTAssertEqual(visited.mounted(selected: .scripts), [.scripts], "mounted while selected")
        XCTAssertEqual(visited.mounted(selected: .general), [.general], "dropped once another pane is selected")
        XCTAssertTrue(SettingsPaneID.allCases.filter { $0 != .scripts }.allSatisfy(\.retainsView))
    }

    func testDeckHoldsOnlyRetainedPanesInStableOrder() {
        var visited = SettingsVisitedPanes()
        visited.visit(.about)
        visited.visit(.appearance)
        visited.visit(.scripts)
        XCTAssertEqual(visited.deck(selected: .scripts), [.appearance, .about], "Scripts renders in its own layer, not the deck")
        XCTAssertEqual(visited.deck(selected: .capture), [.appearance, .capture, .about], "a retained selected pane is in the deck")
        XCTAssertEqual(visited.deck(selected: .about), [.appearance, .about])
        XCTAssertEqual(SettingsVisitedPanes().deck(selected: .scripts), [], "nothing in the deck before any retained visit")
    }

    // MARK: - Activation hook

    /// A kept-alive pane runs `onSettingsPaneActivated` on its first appearance while active and again on every
    /// later activation, never while hidden. Needs a window server, so it runs only with `CLIPPY_UI_HARNESS=1`.
    @MainActor
    func testActivationHookRunsOnEveryActivation() throws {
        guard ProcessInfo.processInfo.environment["CLIPPY_UI_HARNESS"] == "1" else {
            throw XCTSkip("Set CLIPPY_UI_HARNESS=1 to host a view in a real window")
        }
        let probe = ActivationProbe()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ActivationProbeView(probe: probe))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        func pump() {
            let end = Date().addingTimeInterval(0.3)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        pump()
        XCTAssertEqual(probe.runs, 1, "first appearance while active")
        probe.active = false
        pump()
        XCTAssertEqual(probe.runs, 1, "hiding the pane does not refresh")
        probe.active = true
        pump()
        XCTAssertEqual(probe.runs, 2, "second visit refreshes")
        probe.active = false
        pump()
        probe.active = true
        pump()
        XCTAssertEqual(probe.runs, 3, "third visit refreshes")
    }

    // MARK: - Off-main loads

    func testStorageUsageLoadRunsOffTheMainThread() async {
        let ranOnMain = LockedFlag()
        let loaded = await StorageUsageLoad.loadOffMain {
            ranOnMain.set(Thread.isMainThread)
            return StorageUsage(count: 7, ceiling: 100)
        }
        XCTAssertEqual(loaded.usage, StorageUsage(count: 7, ceiling: 100))
        XCTAssertNil(loaded.error)
        XCTAssertFalse(ranOnMain.value, "the database read must not run on the main thread")
    }

    func testStorageUsageLoadOffMainReportsFailure() async {
        struct Boom: LocalizedError { var errorDescription: String? { "disk is read-only" } }
        let loaded = await StorageUsageLoad.loadOffMain { throw Boom() }
        XCTAssertNil(loaded.usage)
        XCTAssertTrue(loaded.error?.contains("disk is read-only") == true)
    }

    // MARK: - Sound sections

    func testSoundSectionsKeepFirstSeenGroupOrderAndOptionOrder() {
        let options = [
            SoundOption(id: "a", label: "A", group: "Classic"),
            SoundOption(id: "b", label: "B", group: "Dock"),
            SoundOption(id: "c", label: "C", group: "Classic"),
        ]
        let sections = SoundSection.grouping(options)
        XCTAssertEqual(sections.map(\.group), ["Classic", "Dock"])
        XCTAssertEqual(sections[0].options.map(\.id), ["a", "c"])
        XCTAssertEqual(sections[1].options.map(\.id), ["b"])
        XCTAssertEqual(sections.flatMap(\.options).count, options.count, "no option is lost")
    }
}

@MainActor @Observable
private final class ActivationProbe {
    var active = true
    var runs = 0
}

private struct ActivationProbeView: View {
    let probe: ActivationProbe

    var body: some View {
        Color.clear
            .onSettingsPaneActivated { probe.runs += 1 }
            .environment(\.settingsPaneActive, probe.active)
    }
}

/// A flag set from a background closure and read after the await.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    func set(_ newValue: Bool) {
        lock.lock()
        defer { lock.unlock() }
        flag = newValue
    }
}
