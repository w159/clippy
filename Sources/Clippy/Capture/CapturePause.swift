import Foundation
import Observation

/// Pauses clipboard capture now, for a set time or until resumed. Shared by the menu bar menu,
/// the panel footer and the command palette; `onChange` keeps `ClipboardMonitor.isPaused` and the
/// menu bar icon in step. A timed pause ends by itself, also across sleep (the timer uses the
/// continuous clock, and `resumeIfDue()` runs again on wake). A pause does not survive a relaunch.
@MainActor
@Observable
final class CapturePause {
    static let shared = CapturePause()

    /// How long a pause lasts.
    enum Length: String, CaseIterable, Identifiable, Sendable {
        case fiveMinutes, fifteenMinutes, oneHour, untilResumed

        var id: String { rawValue }

        /// Nil for a pause that lasts until resumed.
        var seconds: TimeInterval? {
            switch self {
            case .fiveMinutes: return 5 * 60
            case .fifteenMinutes: return 15 * 60
            case .oneHour: return 60 * 60
            case .untilResumed: return nil
            }
        }

        /// Menu title ("For 15 Minutes").
        var title: String {
            switch self {
            case .fiveMinutes: return "For 5 Minutes"
            case .fifteenMinutes: return "For 15 Minutes"
            case .oneHour: return "For 1 Hour"
            case .untilResumed: return "Until I Resume"
            }
        }
    }

    private(set) var isPaused = false
    /// When a timed pause ends; nil while capturing or for a pause until resumed.
    private(set) var resumeDate: Date?

    /// Called with the new paused state after every change.
    @ObservationIgnored var onChange: ((Bool) -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let clock: () -> Date

    init(clock: @escaping () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Pauses capture for `length`, replacing any pause in effect.
    func pause(_ length: Length) {
        pause(seconds: length.seconds)
    }

    /// Pauses capture for `seconds`, or until resumed when nil. `pause(_:)` is the public face; tests use
    /// this for short pauses.
    func pause(seconds: TimeInterval?) {
        timer?.cancel()
        timer = nil
        let now = clock()
        resumeDate = seconds.map { now.addingTimeInterval($0) }
        isPaused = true
        if let seconds { scheduleResume(after: seconds) }
        onChange?(true)
    }

    /// Resumes capture now.
    func resume() {
        timer?.cancel()
        timer = nil
        let wasPaused = isPaused
        isPaused = false
        resumeDate = nil
        if wasPaused { onChange?(false) }
    }

    /// Toggles between capturing and a pause until resumed (the menu's plain "Pause Capture").
    func toggle() {
        if isPaused { resume() } else { pause(.untilResumed) }
    }

    /// Ends a timed pause whose time has come. Returns true when it resumed.
    @discardableResult
    func resumeIfDue() -> Bool {
        guard isPaused, let resumeDate, clock() >= resumeDate else { return false }
        resume()
        return true
    }

    /// "Paused until 3:45 PM" or "Paused" for a pause until resumed.
    var statusText: String {
        guard isPaused else { return "Capturing" }
        guard let resumeDate else { return "Capture paused" }
        return "Paused until \(resumeDate.formatted(date: .omitted, time: .shortened))"
    }

    private func scheduleResume(after seconds: TimeInterval) {
        timer = Task { [weak self] in
            // Task.sleep runs on the continuous clock, so time asleep counts toward the pause.
            try? await Task.sleep(for: .seconds(seconds))
            // Resume outright rather than re-reading the wall clock, which can lag the continuous
            // clock by a few milliseconds and would leave the pause on.
            guard !Task.isCancelled else { return }
            self?.resume()
        }
    }
}
