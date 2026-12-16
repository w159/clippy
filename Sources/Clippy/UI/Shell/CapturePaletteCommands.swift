import Foundation

/// Palette commands for 3.0's privacy and link features: pause or resume capture, forget recent clips,
/// and copy the selected link without tracking. Pure over its inputs so tests can check what is offered.
enum CapturePaletteCommands {
    static let identifiers = [
        "capture-pause-15", "capture-pause-60", "capture-pause-until", "capture-resume",
        "forget-15", "forget-60", "forget-1440", "copy-clean-link",
    ]

    /// - Parameters:
    ///   - isPaused: Capture is paused now (offers Resume instead of the pauses).
    ///   - selectedText: The selected clip's text when it is one non-sensitive text clip; nil otherwise.
    static func make(isPaused: Bool, selectedText: String?, pause: @escaping (CapturePause.Length) -> Void,
                     resume: @escaping () -> Void, forget: @escaping (ForgetWindow) -> Void,
                     copy: @escaping (String) -> Void) -> [ClosurePaletteCommand] {
        var commands: [ClosurePaletteCommand] = []
        if isPaused {
            commands.append(ClosurePaletteCommand(
                id: "capture-resume", title: "Resume Capture", symbol: "play.circle",
                keywords: ["unpause", "start", "record", "clipboard"], section: .settings, perform: resume))
        } else {
            commands.append(ClosurePaletteCommand(
                id: "capture-pause-15", title: "Pause Capture for 15 Minutes", symbol: "pause.circle",
                keywords: ["stop", "private", "privacy", "record"], section: .settings,
                perform: { pause(.fifteenMinutes) }))
            commands.append(ClosurePaletteCommand(
                id: "capture-pause-60", title: "Pause Capture for 1 Hour", symbol: "pause.circle",
                keywords: ["stop", "private", "privacy", "record"], section: .settings,
                perform: { pause(.oneHour) }))
            commands.append(ClosurePaletteCommand(
                id: "capture-pause-until", title: "Pause Capture Until Resumed", symbol: "pause.circle",
                keywords: ["stop", "private", "privacy", "record"], section: .settings,
                perform: { pause(.untilResumed) }))
        }
        for window in ForgetWindow.allCases {
            commands.append(ClosurePaletteCommand(
                id: "forget-\(Int(window.seconds / 60))",
                title: "Forget Clips: \(window.menuTitle)",
                symbol: "eraser",
                keywords: ["delete", "recent", "privacy", "oops", "remove", "history"],
                perform: { forget(window) }))
        }
        if let selectedText, let cleaned = LinkCleaner.cleaned(selectedText) {
            commands.append(ClosurePaletteCommand(
                id: "copy-clean-link", title: "Copy Link Without Tracking", subtitle: cleaned,
                symbol: "link.badge.plus", keywords: ["utm", "tracking", "clean", "url", "strip"],
                perform: { copy(cleaned) }))
        }
        return commands
    }
}
