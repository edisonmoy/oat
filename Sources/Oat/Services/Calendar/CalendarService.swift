import EventKit
import Foundation
import OatCore

/// Calendar access through EventKit: upcoming events for the sidebar, and
/// the event happening now, which titles a detected meeting and tells the
/// detector whether a browser using the mic is in a video call.
///
/// Access is asked for on first use (`NSCalendarsFullAccessUsageDescription`).
final class CalendarService: @unchecked Sendable {
    private let store = EKEventStore()

    var isAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    @discardableResult
    func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    /// Timed (not all-day) events starting in the next `days` days, soonest first.
    func upcomingEvents(days: Int = 7) -> [EKEvent] {
        guard isAuthorized else { return [] }
        let now = Date()
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: now) else { return [] }
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-15 * 60), end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
    }

    func event(withIdentifier id: String) -> EKEvent? {
        guard isAuthorized else { return nil }
        return store.event(withIdentifier: id)
    }

    /// The timed event in progress now (from 5 minutes before its start),
    /// preferring one with a video link.
    func currentContext(at now: Date = Date()) -> CalendarContext? {
        guard isAuthorized else { return nil }
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600),
                                                 end: now.addingTimeInterval(3600), calendars: nil)
        let candidates = store.events(matching: predicate).filter {
            !$0.isAllDay && $0.startDate.addingTimeInterval(-5 * 60) <= now && $0.endDate > now
        }
        let contexts = candidates.map(Self.context(for:))
        return contexts.first(where: \.hasVideoLink) ?? contexts.first
    }

    static func context(for event: EKEvent) -> CalendarContext {
        let title: String = event.title ?? ""
        let text = [event.location, event.notes, event.url?.absoluteString].compactMap { $0 }.joined(separator: "\n")
        return CalendarContext(
            eventId: event.eventIdentifier ?? event.calendarItemIdentifier,
            title: title.isEmpty ? "Untitled meeting" : title,
            start: event.startDate, end: event.endDate,
            hasVideoLink: MeetingDetector.containsVideoLink(text),
            attendees: attendees(from: event).map { PersonRef(name: $0.name, email: $0.email) })
    }

    /// Attendees with a name or email. `meetingId` is set by the caller.
    static func attendees(from event: EKEvent) -> [Attendee] {
        (event.attendees ?? []).compactMap { participant in
            let url = participant.url.absoluteString
            let email = url.lowercased().hasPrefix("mailto:") ? String(url.dropFirst("mailto:".count)) : nil
            let name = participant.name?.trimmingCharacters(in: .whitespaces)
            guard let display = (name?.isEmpty == false ? name : email) else { return nil }
            return Attendee(meetingId: 0, name: display, email: email)
        }
    }
}
