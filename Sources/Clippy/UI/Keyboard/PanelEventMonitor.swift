import AppKit
import os

/// Local NSEvent monitors for the panel: right-clicks (so a right-clicked card
/// can be selected before its context menu builds, KEY-07) and modifier changes
/// (so quick-paste badges show only while the chord is held, FEAT-03).
final class PanelEventMonitor {
    private var tokens: [Any] = []

    /// Installs the monitors, replacing any previous ones. Handlers run on the main thread.
    func start(onRightMouseDown: @escaping () -> Void, onFlagsChanged: @escaping (NSEvent.ModifierFlags) -> Void) {
        stop()
        if let token = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown, handler: { event in
            onRightMouseDown()
            return event
        }) { tokens.append(token); Self.installed.withLock { $0 += 1 } }
        if let token = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { event in
            onFlagsChanged(event.modifierFlags)
            return event
        }) { tokens.append(token); Self.installed.withLock { $0 += 1 } }
    }

    /// True while the monitors are installed.
    var isRunning: Bool { !tokens.isEmpty }

    /// Monitors installed across every instance (tests assert a hidden panel holds none).
    static var installedCount: Int { installed.withLock { $0 } }
    private static let installed = OSAllocatedUnfairLock(initialState: 0)

    func stop() {
        guard !tokens.isEmpty else { return }
        let removed = tokens.count
        Self.installed.withLock { $0 -= removed }
        tokens.forEach(NSEvent.removeMonitor)
        tokens.removeAll()
    }

    deinit { stop() }
}
