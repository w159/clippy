import AppKit
import SwiftUI
import XCTest
@testable import Clippy

// MARK: - Shared perf helpers (file scope: used by PanelHarnessTests and SettingsLatencyHarnessTests)

/// Prints `PERFMEASURE <key> <value> <unit>`.
func perfReport(_ key: String, _ value: Double, _ unit: String) {
    print("PERFMEASURE \(key) \(String(format: "%.1f", value)) \(unit)")
}

func perfMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let parts = (ContinuousClock.now - start).components
    return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
}

/// Last `count` lines of a text file (empty when unreadable).
func perfTail(_ path: String, count: Int = 20) -> String {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
    return text.components(separatedBy: "\n").suffix(count).joined(separator: "\n")
}

/// Runs the main run loop for `seconds`.
func perfPump(_ seconds: TimeInterval) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

struct PerfSampler {
    let process: Process
    /// When the process started; the exit deadline counts from here.
    let startedAt: Date
    /// Length given to `/usr/bin/sample`; the exit deadline is this plus a grace period.
    let seconds: Int
    let stdoutPath: String
    let stderrPath: String
}

/// Blocks until `sample` reports "Sampling process" (it has attached and is taking samples), so the phase that follows
/// is what gets sampled and not the wait. Gives up after 10 s (then waits 1.5 s more as a last resort) or as soon as
/// the process has exited. Sleeps the main thread: `sample` attaches from outside and needs nothing from this
/// process's run loop.
private func perfWaitForSamplerAttach(_ sampler: PerfSampler) {
    let deadline = Date().addingTimeInterval(10)
    while sampler.process.isRunning {
        let output = perfTail(sampler.stdoutPath, count: 50) + perfTail(sampler.stderrPath, count: 50)
        if output.contains("Sampling process") { return }
        if Date() >= deadline {
            Thread.sleep(forTimeInterval: 1.5)
            return
        }
        Thread.sleep(forTimeInterval: 0.05)
    }
}

/// Starts `/usr/bin/sample` on this process (`seconds` long, 1 ms interval). Never fails the test; returns nil when
/// unavailable. stdout and stderr go to files, not pipes: nobody reads a pipe while the walk runs, and a full pipe
/// blocks the child.
func perfStartSampler(outputPath: String, seconds: Int = 6) -> PerfSampler? {
    let stdoutPath = outputPath + ".stdout"
    let stderrPath = outputPath + ".stderr"
    for path in [outputPath, stdoutPath, stderrPath] { try? FileManager.default.removeItem(atPath: path) }
    guard FileManager.default.createFile(atPath: stdoutPath, contents: nil),
          FileManager.default.createFile(atPath: stderrPath, contents: nil),
          let stdoutHandle = FileHandle(forWritingAtPath: stdoutPath),
          let stderrHandle = FileHandle(forWritingAtPath: stderrPath)
    else {
        print("SAMPLE unavailable: could not create the sampler log files")
        return nil
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    process.arguments = [String(getpid()), String(seconds), "1", "-mayDie", "-file", outputPath]
    process.standardOutput = stdoutHandle
    process.standardError = stderrHandle
    do {
        try process.run()
        let sampler = PerfSampler(process: process, startedAt: Date(), seconds: seconds,
                                  stdoutPath: stdoutPath, stderrPath: stderrPath)
        perfWaitForSamplerAttach(sampler)
        return sampler
    } catch {
        print("SAMPLE unavailable: \(error)")
        return nil
    }
}

/// Waits for the sampler (deadline: its length plus 30 s from its start), then prints the main thread call tree and
/// the top-of-stack summary, every line tagged `SAMPLE[<phase>]` / `SAMPLETOP[<phase>]`. With `stopEarly` the sampler
/// is interrupted first (SIGINT makes `sample` write its report), so a phase that is shorter than the sampler's
/// length is not padded with idle time.
func perfFinishSampler(_ sampler: PerfSampler?, outputPath: String, phase: String, stopEarly: Bool = false) {
    guard let sampler else { return }
    let process = sampler.process
    var deadline = sampler.startedAt.addingTimeInterval(Double(sampler.seconds) + 30)
    if stopEarly && process.isRunning {
        process.interrupt()
        // Symbolicating a long phase (400 arrow presses at 1 ms) takes `sample` well over 10 s, so it gets 90 s to
        // write its report; a stuck sampler still cannot stall the test past that.
        deadline = min(deadline, Date().addingTimeInterval(90))
    }
    while process.isRunning && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.1)
    }
    if process.isRunning {
        kill(process.processIdentifier, SIGKILL)
        print("SAMPLE[\(phase)] unavailable: sample did not exit before its deadline")
        print("SAMPLE[\(phase)] stderr tail: \(perfTail(sampler.stderrPath))")
        return
    }
    guard process.terminationStatus == 0,
          let text = try? String(contentsOfFile: outputPath, encoding: .utf8) else {
        print("SAMPLE[\(phase)] unavailable: exit status \(process.terminationStatus), output file "
            + (FileManager.default.fileExists(atPath: outputPath) ? "present" : "missing"))
        print("SAMPLE[\(phase)] stderr tail: \(perfTail(sampler.stderrPath))")
        print("SAMPLE[\(phase)] stdout tail: \(perfTail(sampler.stdoutPath))")
        return
    }
    let lines = text.components(separatedBy: "\n")

    func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
    func sampleCount(_ line: String) -> Int {
        let digits = line.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits) ?? 0
    }
    func isTerminator(_ line: String) -> Bool {
        line.contains("Total number in stack") || line.contains("Sort by top of stack")
    }

    guard let graph = lines.firstIndex(where: { $0.hasPrefix("Call graph:") }),
          let mainStart = lines[graph...].firstIndex(where: {
              $0.contains("Thread_") && ($0.contains("com.apple.main-thread") || $0.contains(": Main Thread"))
          })
    else {
        print("SAMPLE[\(phase)] unavailable: main thread block not found")
        for line in lines.prefix(25) { print("SAMPLE[\(phase)] head: \(line)") }
        for line in lines.filter({ $0.contains("Thread_") }).prefix(10) { print("SAMPLE[\(phase)] thread: \(line)") }
        return
    }
    let mainIndent = indent(lines[mainStart])
    print("SAMPLE[\(phase)] \(lines[mainStart])")
    // One line per place where the time divides: a frame that holds (nearly) all of its caller's samples is skipped
    // unless it is Clippy's own, so the whole tree fits. Printed in full, a deep SwiftUI layout pass used up the
    // line limit before the second half of an arrow press was reached. `<depth> <samples> <symbol> [module]`.
    let floor = max(8, sampleCount(lines[mainStart]) / 100)
    var path: [(depth: Int, count: Int)] = []
    var printed = 0
    for line in lines[(mainStart + 1)...] where printed < 700 {
        if isTerminator(line) || (line.contains("Thread_") && indent(line) == mainIndent) { break }
        guard let digit = line.firstIndex(where: { $0.isNumber }) else { continue }
        let depth = line.distance(from: line.startIndex, to: digit)
        let count = sampleCount(line)
        while let last = path.last, last.depth >= depth { path.removeLast() }
        let caller = path.last?.count ?? 0
        path.append((depth, count))
        guard count >= floor else { continue }
        let isClippy = line.contains("(in ClippyPackageTests)")
        guard isClippy || Double(count) < Double(caller) * 0.97 else { continue }
        let frame = line[digit...].drop { $0.isNumber }.trimmingCharacters(in: .whitespaces)
        let symbol = frame.components(separatedBy: "  (in ")
        let module = symbol.count > 1 ? symbol[1].prefix { $0 != ")" } : ""
        print("SAMPLE[\(phase)] \(path.count) \(count) \(symbol[0].prefix(170)) [\(module)]")
        printed += 1
    }

    // Inclusive samples per Clippy frame on the main thread (app code only, harness frames left out), so a view that
    // costs time on every keypress shows by name even when it sits deeper than the printed tree. A frame nested in
    // another occurrence of itself is counted once.
    var clippyTotals: [String: Int] = [:]
    var stack: [(depth: Int, symbol: String)] = []
    for line in lines[(mainStart + 1)...] {
        if isTerminator(line) || (line.contains("Thread_") && indent(line) <= mainIndent) { break }
        guard let digit = line.firstIndex(where: { $0.isNumber }) else { continue }
        let depth = line.distance(from: line.startIndex, to: digit)
        let rest = line[digit...]
        let count = Int(rest.prefix { $0.isNumber }) ?? 0
        guard let module = rest.range(of: "  (in ") else { continue }
        let symbol = rest[rest.index(rest.startIndex, offsetBy: String(count).count)..<module.lowerBound]
            .trimmingCharacters(in: .whitespaces)
        while let last = stack.last, last.depth >= depth { stack.removeLast() }
        let isClippy = rest[module.upperBound...].hasPrefix("ClippyPackageTests)")
            || rest[module.upperBound...].hasPrefix("Clippy)")
        let isHarness = symbol.contains("PanelHarnessTests") || symbol.contains("perf") || symbol.contains("latency")
        if isClippy, !isHarness, !stack.contains(where: { $0.symbol == symbol }) {
            clippyTotals[symbol, default: 0] += count
        }
        stack.append((depth, symbol))
    }
    for (symbol, count) in clippyTotals.sorted(by: { $0.value > $1.value }).prefix(60) {
        print("SAMPLECLIPPY[\(phase)] \(count) \(symbol.prefix(220))")
    }

    if let top = lines.firstIndex(where: { $0.contains("Sort by top of stack, same collapsed") }) {
        for line in lines[(top + 1)...].prefix(40) { print("SAMPLETOP[\(phase)] \(line)") }
    }
}

/// Panel timing and idle cost, printed as `PERFMEASURE <key> <value> <unit>` lines. Same gate as the rest of the
/// harness (`CLIPPY_UI_HARNESS=1`). Bounds are generous safety nets; the printed numbers are the evidence.
extension PanelHarnessTests {
    private static let perfClipCount = 5_000

    private func perfSeededStore() throws -> ClipStore {
        let db = try makeTestDatabase(self)
        let now = Date()
        try db.dbQueue.write { conn in
            for index in 0..<Self.perfClipCount {
                var clip = makeTextClip("perf clip number \(index) invoice meeting swift",
                                        createdAt: now.addingTimeInterval(-Double(index)))
                try clip.insert(conn)
            }
        }
        return ClipStore(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyPerf-\(UUID())")))
    }

    private func perfPanelView(_ store: ClipStore) -> some View {
        ClipListView(
            store: store,
            onPaste: { _, _ in }, onPasteMany: { _, _, _ in }, onPasteFile: { _, _ in }, onPrimary: { _ in },
            onSendKeystrokes: { _ in }, onEdit: { _ in }, onClose: {}, onOpenSettings: {}
        ).clippyDesignSystem()
    }

    /// Process CPU time (user + system) in seconds.
    private func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Resident set size in megabytes from `mach_task_basic_info`.
    private func residentMegabytes() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    func testPerfPanelOpenAndScroll() throws {
        store = try perfSeededStore()
        pump(until: "clips loaded") { !self.store.clips.isEmpty }

        LayoutProbe.shared.reset()
        let start = ContinuousClock.now
        show(perfPanelView(store), size: Self.defaultPanelSize, appearance: .aqua, panelChrome: true)
        pump(until: "first row laid out") {
            ["row.comfortable", "row.compact", "row.tile"].contains { LayoutProbe.shared.frames[$0] != nil }
        }
        let opened = perfMilliseconds(since: start)
        perfReport("panel.open.ms", opened, "ms")
        XCTAssertLessThan(opened, 10_000)

        // Walk the keyboard cursor to the last row: the list scrolls with it, one step per redraw.
        pump(until: "search field focused") { self.window.firstResponder is NSTextView }
        let rows = store.clips.count
        let samplePath = (NSTemporaryDirectory() as NSString).appendingPathComponent("clippy-scroll-sample.txt")
        let sampleEnabled = ProcessInfo.processInfo.environment["CLIPPY_PERF_SAMPLE"] == "1"
        // 100 s is only a cap: perfFinishSampler interrupts it when the walk ends, so the report covers the walk only.
        let sampler = sampleEnabled ? perfStartSampler(outputPath: samplePath, seconds: 100) : nil
        let scrollStart = ContinuousClock.now
        for _ in 0..<max(0, rows - 1) {
            press(.downArrow)
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        // Measured before the sampler is finished: its report wait is not part of the scroll.
        let scrolled = perfMilliseconds(since: scrollStart)
        if sampleEnabled { perfFinishSampler(sampler, outputPath: samplePath, phase: "scroll", stopEarly: true) }
        // `press` itself pumps the run loop for 10 ms (KeyboardHarness.swift:62) and the loop adds 1 ms, so
        // subtract that fixed 11 ms per press to leave the app's own cost.
        let presses = max(1, rows - 1)
        let perPress = max(0, scrolled / Double(presses) - 11)
        perfReport("scroll.ms", scrolled, "ms")
        perfReport("scroll.perpress.ms", perPress, "ms")
        print("PERFMEASURE scroll.rows \(rows) rows")
        // Regression guard for the CI runner VM (slow): the code before 2.4.2 measured about 655 ms per press
        // there and 2.4.2 about 250 ms. The remaining cost is inside SwiftUI's own graph and layout work.
        XCTAssertLessThan(perPress, 400, "one Down Arrow must stay under 400 ms on the CI runner VM (pre-2.4.2: ~655 ms, 2.4.2: ~250 ms)")
        XCTAssertLessThan(scrolled, 120_000)
    }

    func testPerfIdleCostWithPanelHidden() throws {
        store = try perfSeededStore()
        pump(until: "clips loaded") { !self.store.clips.isEmpty }
        let db = try makeTestDatabase(self)
        let monitor = ClipboardMonitor(database: db, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyPerfIdle-\(UUID())")))
        monitor.start()
        window?.orderOut(nil)
        pump(seconds: 1)

        let cpuBefore = processCPUSeconds()
        let wallStart = ContinuousClock.now
        pump(seconds: 5)
        let wall = perfMilliseconds(since: wallStart) / 1000
        let percent = (processCPUSeconds() - cpuBefore) / max(wall, 0.001) * 100
        perfReport("idle.cpu.percent", percent, "percent")
        perfReport("idle.rss.mb", residentMegabytes(), "MB")
        XCTAssertLessThan(percent, 50, "an idle hidden panel with the monitor polling must stay quiet")
    }
}
