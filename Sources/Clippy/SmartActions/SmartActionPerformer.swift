import AppKit

/// Runs a `SmartAction`. URL-based actions hand off to the user's default app for the scheme;
/// copy actions go through `copy` so the panel's own write is not captured as a new clip.
@MainActor
enum SmartActionPerformer {
    /// What happened, for the row's feedback.
    enum Outcome: Equatable {
        case opened
        case copied
        case failed(String)
    }

    static func perform(_ action: SmartAction, copy: (String) -> Void,
                        open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Outcome {
        switch action {
        case .copyCleanLink(_, let cleaned):
            copy(cleaned)
            return .copied
        case .copyCodeText(let text):
            copy(text)
            return .copied
        case .addToCalendar(let draft):
            do {
                let file = try CalendarInvite.write(draft)
                return open(file) ? .opened : .failed("No calendar app opened the event.")
            } catch {
                ClippyLog.error("could not write the calendar event: \(error)", category: ClippyLog.storage)
                return .failed("Could not create the calendar event.")
            }
        default:
            guard let url = url(for: action) else { return .failed("That action is not available.") }
            return open(url) ? .opened : .failed("No app could open it.")
        }
    }

    /// The URL an open-style action hands to the system; nil for copy and calendar actions.
    nonisolated static func url(for action: SmartAction) -> URL? {
        switch action {
        case .openLink(let url):
            return url
        case .email(let address):
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = address
            return components.url
        case .call(let number):
            let dialable = number.filter { $0.isNumber || $0 == "+" }
            guard dialable.contains(where: \.isNumber) else { return nil }
            return URL(string: "tel:\(dialable)")
        case .showInMaps(let address):
            var components = URLComponents()
            components.scheme = "maps"
            components.host = ""
            components.queryItems = [URLQueryItem(name: "q", value: address.replacingOccurrences(of: "\n", with: ", "))]
            return components.url
        case .copyCleanLink, .copyCodeText, .addToCalendar:
            return nil
        }
    }
}
