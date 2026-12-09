import Foundation

/// Identifies a call by its meeting code, from a link in a calendar event or
/// from the title of the window the call is in.
public enum CallIdentity {
    /// Codes found in event text: "meet:abc-defg-hij", "zoom:81234567890",
    /// "teams:<meeting id>", "webex:<path>".
    public static func ids(inText text: String) -> Set<String> {
        let lower = text.lowercased()
        var ids = Set<String>()
        for match in matches(#"meet\.google\.com/([a-z]{3}-[a-z]{4}-[a-z]{3})"#, in: lower) { ids.insert("meet:\(match)") }
        for match in matches(#"zoom\.us/(?:j|w|my|wc/join)/(\d{9,12})"#, in: lower) { ids.insert("zoom:\(match)") }
        for match in matches(#"teams\.(?:microsoft|live)\.com/(?:l/)?meet(?:up-join)?/([^\s/?"'<>]+)"#, in: lower) {
            ids.insert("teams:\(match)")
        }
        for match in matches(#"[a-z0-9-]+\.webex\.com/(?:meet|join|[a-z0-9-]+/j\.php\?mtid=)/?([a-z0-9._-]+)"#, in: lower) {
            ids.insert("webex:\(match)")
        }
        return ids
    }

    /// Codes visible in window titles. Meet tabs are titled "Meet - abc-defg-hij";
    /// Zoom shows the meeting ID in some windows.
    public static func ids(inWindowTitles titles: [String]) -> Set<String> {
        var ids = Set<String>()
        for title in titles.map({ $0.lowercased() }) {
            for match in matches(#"(?<![a-z])([a-z]{3}-[a-z]{4}-[a-z]{3})(?![a-z])"#, in: title) { ids.insert("meet:\(match)") }
            for match in matches(#"meeting id:?\s*([\d ]{9,14}\d)"#, in: title) {
                ids.insert("zoom:\(match.filter(\.isNumber))")
            }
        }
        return ids
    }

    /// A window that is a call: one showing a meeting code, a Meet tab, or a
    /// browser Zoom/Webex/Teams meeting.
    public static func isCallWindow(_ titles: [String]) -> Bool {
        if !ids(inWindowTitles: titles).isEmpty { return true }
        return titles.map { $0.lowercased() }.contains { title in
            title.hasPrefix("meet - ") || title.hasPrefix("meet: ") || title.contains("zoom meeting")
                || title.contains("webex meeting") || title.contains("| microsoft teams")
        }
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { result in
            guard result.numberOfRanges > 1, let r = Range(result.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }
}

/// Decides which calendar event a call belongs to.
///
/// 1. If the call's code is known (from a window title), only an event that
///    links to that code matches. No such event means an unscheduled call:
///    better untitled than the wrong meeting.
/// 2. Else an event whose title appears in a window title (Teams, Zoom).
/// 3. Else by time: events from 5 minutes before start to their end,
///    preferring ones with a call link, then the start closest to now.
/// Declined events never match.
public enum EventMatcher {
    public static func match(_ events: [CalendarContext], at now: Date,
                             windowTitles: [String] = []) -> CalendarContext? {
        let events = events.filter { !$0.declined }
        let callIds = CallIdentity.ids(inWindowTitles: windowTitles)
        if !callIds.isEmpty {
            return events
                .filter { !$0.callIds.isDisjoint(with: callIds) }
                .min { distance($0, now) < distance($1, now) }
        }

        let current = events.filter { $0.start.addingTimeInterval(-5 * 60) <= now && now < $0.end }
        let titles = windowTitles.map { $0.lowercased() }
        if let byTitle = current.first(where: { event in
            let name = event.title.lowercased()
            return name.count >= 4 && titles.contains { $0.contains(name) }
        }) {
            return byTitle
        }
        return current.min { lhs, rhs in
            if lhs.hasVideoLink != rhs.hasVideoLink { return lhs.hasVideoLink }
            return abs(lhs.start.timeIntervalSince(now)) < abs(rhs.start.timeIntervalSince(now))
        }
    }

    /// Events worth offering when the user changes the event: ones around
    /// `now`, closest first.
    public static func nearby(_ events: [CalendarContext], at now: Date,
                              within window: TimeInterval = 3 * 3600) -> [CalendarContext] {
        events
            .filter { !$0.declined && $0.end > now.addingTimeInterval(-window) && $0.start < now.addingTimeInterval(window) }
            .sorted { distance($0, now) < distance($1, now) }
    }

    /// 0 while the event is on; otherwise how far it is from now.
    static func distance(_ event: CalendarContext, _ now: Date) -> TimeInterval {
        if event.start <= now && now < event.end { return 0 }
        return min(abs(event.start.timeIntervalSince(now)), abs(event.end.timeIntervalSince(now)))
    }
}
