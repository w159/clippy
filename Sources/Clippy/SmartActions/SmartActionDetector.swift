import Foundation

/// Finds the actions a text clip offers (links, email addresses, phone numbers, street addresses, dates)
/// with `NSDataDetector`. Pure and thread-safe; callers run it off the main thread.
enum SmartActionDetector {
    /// Only the start of a long clip is scanned: actions are for what a person copied to act on,
    /// and the detector is linear in the input.
    static let maxScannedCharacters = 4_000
    /// The most actions one clip offers.
    static let maxActions = 6
    /// Dates further in the past than this are history, not something to add to a calendar.
    static let pastDateTolerance: TimeInterval = 86_400

    private static let detector = try? NSDataDetector(types:
        NSTextCheckingResult.CheckingType.link.rawValue
        | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        | NSTextCheckingResult.CheckingType.address.rawValue
        | NSTextCheckingResult.CheckingType.date.rawValue)

    /// The actions for `text`, in the order they appear, at most `maxActions`, without duplicates.
    /// `now` decides which dates are in the past.
    static func actions(for text: String, now: Date = Date()) -> [SmartAction] {
        let scanned = String(text.prefix(maxScannedCharacters))
        guard let detector, scanned.contains(where: { !$0.isWhitespace }) else { return [] }
        let range = NSRange(scanned.startIndex..., in: scanned)
        var found: [SmartAction] = []
        var seen = Set<String>()
        func add(_ action: SmartAction) {
            guard found.count < maxActions, seen.insert(action.id).inserted else { return }
            found.append(action)
        }
        for match in detector.matches(in: scanned, options: [], range: range) {
            guard found.count < maxActions, let matchRange = Range(match.range, in: scanned) else { continue }
            let matched = String(scanned[matchRange])
            switch match.resultType {
            case .link:
                guard let url = match.url else { continue }
                for action in linkActions(url: url, matchedText: matched) { add(action) }
            case .phoneNumber:
                if let number = match.phoneNumber, number.filter(\.isNumber).count >= 7 { add(.call(number)) }
            case .address:
                let address = matched.trimmingCharacters(in: .whitespacesAndNewlines)
                if !address.isEmpty { add(.showInMaps(address)) }
            case .date:
                if let draft = calendarDraft(match: match, matchedText: matched, in: scanned, now: now) {
                    add(.addToCalendar(draft))
                }
            default:
                continue
            }
        }
        return found
    }

    /// Actions for one detected link: mail for mailto, open (and clean, when it carries tracking) for web links.
    static func linkActions(url: URL, matchedText: String) -> [SmartAction] {
        switch url.scheme?.lowercased() {
        case "mailto":
            let address = url.absoluteString.dropFirst("mailto:".count)
                .split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            let decoded = address.removingPercentEncoding ?? address
            return decoded.contains("@") ? [.email(decoded)] : []
        case "http", "https":
            var actions: [SmartAction] = [.openLink(url)]
            if let cleaned = LinkCleaner.cleaned(matchedText) {
                actions.append(.copyCleanLink(original: matchedText, cleaned: cleaned))
            }
            return actions
        default:
            return []
        }
    }

    /// A calendar draft for a detected date, titled with the line it appears on. Nil for dates in the past.
    static func calendarDraft(match: NSTextCheckingResult, matchedText: String, in text: String,
                              now: Date) -> CalendarEventDraft? {
        guard let start = match.date, start > now.addingTimeInterval(-pastDateTolerance) else { return nil }
        let end = match.duration > 0 ? start.addingTimeInterval(match.duration) : nil
        // NSDataDetector reports an all-day date at noon local time when the text names no time.
        let isAllDay = !mentionsTime(matchedText)
        return CalendarEventDraft(title: eventTitle(for: match.range, in: text), start: start, end: end,
                                  isAllDay: isAllDay, sourceText: matchedText)
    }

    /// True when the date text names a time of day ("3pm", "15:30", "noon").
    static func mentionsTime(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains(":") || lowered.contains("noon") || lowered.contains("midnight") { return true }
        // "3pm", "3 pm", "11am"
        let pattern = #"\d\s?(am|pm|a\.m\.|p\.m\.)"#
        return lowered.range(of: pattern, options: .regularExpression) != nil
    }

    /// The trimmed line holding the date, at most 80 characters; "Event" when the line is only the date.
    static func eventTitle(for range: NSRange, in text: String) -> String {
        let ns = text as NSString
        let lineRange = ns.lineRange(for: range)
        let line = ns.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
        let dateText = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, line != dateText else { return "Event" }
        return line.count > 80 ? String(line.prefix(79)) + "\u{2026}" : line
    }
}
