import Foundation

/// Builds an iCalendar (RFC 5545) file for a `CalendarEventDraft`. Opening the file hands the event to the
/// user's calendar app, which asks where to add it: no calendar permission is needed and nothing is added
/// without the user's say.
enum CalendarInvite {
    /// The .ics text for `draft`. `uid` and `stamp` are parameters so tests get stable output.
    static func ics(for draft: CalendarEventDraft, uid: String = UUID().uuidString, stamp: Date = Date(),
                    timeZone: TimeZone = .current) -> String {
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Clippy//Smart Actions//EN",
            "CALSCALE:GREGORIAN",
            "BEGIN:VEVENT",
            "UID:\(uid)",
            "DTSTAMP:\(utcStamp(stamp))",
        ]
        if draft.isAllDay {
            lines.append("DTSTART;VALUE=DATE:\(dateOnly(draft.start, timeZone: timeZone))")
            lines.append("DTEND;VALUE=DATE:\(dateOnly(draft.resolvedEnd, timeZone: timeZone))")
        } else {
            lines.append("DTSTART:\(utcStamp(draft.start))")
            lines.append("DTEND:\(utcStamp(draft.resolvedEnd))")
        }
        lines.append("SUMMARY:\(escape(draft.title))")
        lines.append("DESCRIPTION:\(escape("Added from Clippy: \(draft.sourceText)"))")
        lines.append("END:VEVENT")
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    /// Writes the .ics for `draft` to a fresh file in the temporary directory and returns its URL.
    static func write(_ draft: CalendarEventDraft, directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let folder = directory.appendingPathComponent("ClippyEvents", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).ics")
        try ics(for: draft).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// TEXT value escaping: backslash, semicolon, comma and newlines.
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
    }

    /// Folds a content line longer than 75 octets onto continuation lines that start with a space.
    static func fold(_ line: String) -> String {
        var octets = 0
        var output = ""
        for character in line {
            let size = String(character).utf8.count
            if octets + size > 75 {
                output += "\r\n "
                octets = 1
            }
            output.append(character)
            octets += size
        }
        return output
    }

    static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    static func dateOnly(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
