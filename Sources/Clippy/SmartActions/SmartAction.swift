import Foundation

/// One thing Clippy can do with what a clip contains: open the link it holds, call the number in it,
/// add the date it mentions to Calendar. Found by `SmartActionDetector` (text) and `QRCodeReader` (images);
/// run by `SmartActionPerformer`.
enum SmartAction: Hashable, Sendable, Identifiable {
    /// Opens a web link in the default browser.
    case openLink(URL)
    /// Copies the link without its tracking parameters. `original` is the link as copied.
    case copyCleanLink(original: String, cleaned: String)
    /// Starts a new message to the address in the default mail app.
    case email(String)
    /// Calls the number (FaceTime or iPhone on the Mac).
    case call(String)
    /// Shows the address in Maps.
    case showInMaps(String)
    /// Adds an event at the date found in the text to Calendar.
    case addToCalendar(CalendarEventDraft)
    /// Copies the text a QR code in an image clip holds.
    case copyCodeText(String)

    var id: String {
        switch self {
        case .openLink(let url): return "open:\(url.absoluteString)"
        case .copyCleanLink(let original, _): return "clean:\(original)"
        case .email(let address): return "email:\(address)"
        case .call(let number): return "call:\(number)"
        case .showInMaps(let address): return "maps:\(address)"
        case .addToCalendar(let draft): return "calendar:\(draft.start.timeIntervalSinceReferenceDate):\(draft.title)"
        case .copyCodeText(let text): return "code:\(text)"
        }
    }

    /// Button title, verb first.
    var title: String {
        switch self {
        case .openLink(let url): return "Open \(Self.displayHost(url))"
        case .copyCleanLink: return "Copy Link Without Tracking"
        case .email(let address): return "Email \(address)"
        case .call(let number): return "Call \(number)"
        case .showInMaps: return "Show in Maps"
        case .addToCalendar: return "Add to Calendar"
        case .copyCodeText: return "Copy QR Code Text"
        }
    }

    /// Secondary line under the title, when the title alone is not enough.
    var detail: String? {
        switch self {
        case .copyCleanLink(_, let cleaned): return cleaned
        case .showInMaps(let address): return address.replacingOccurrences(of: "\n", with: ", ")
        case .copyCodeText(let text): return text
        case .addToCalendar(let draft): return "\(draft.whenText) \u{00B7} \(draft.title)"
        case .openLink, .email, .call: return nil
        }
    }

    /// SF Symbol for the action row.
    var symbol: String {
        switch self {
        case .openLink: return "safari"
        case .copyCleanLink: return "link.badge.plus"
        case .email: return "envelope"
        case .call: return "phone"
        case .showInMaps: return "map"
        case .addToCalendar: return "calendar.badge.plus"
        case .copyCodeText: return "qrcode"
        }
    }

    /// The host without a leading "www.", or "Link" when the URL has none.
    static func displayHost(_ url: URL) -> String {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return "Link" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// An event found in clip text, ready to hand to Calendar as an .ics file.
struct CalendarEventDraft: Hashable, Sendable {
    var title: String
    var start: Date
    /// Nil means one hour for a timed event, the whole day for an all-day one.
    var end: Date?
    var isAllDay: Bool
    /// The words in the text that named the date, e.g. "Friday at 3pm".
    var sourceText: String

    /// "Fri, Dec 19, 3:00 PM" or "Fri, Dec 19" for an all-day event, in the user's locale.
    var whenText: String {
        isAllDay
            ? start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            : start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    /// The effective end: the found end, else one hour after a timed start or the next day for all-day events.
    var resolvedEnd: Date {
        if let end, end > start { return end }
        return isAllDay ? start.addingTimeInterval(86_400) : start.addingTimeInterval(3_600)
    }
}
