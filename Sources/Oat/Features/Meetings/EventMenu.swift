import OatCore
import SwiftUI

/// Which calendar event a meeting is. Fixes a wrong guess in one click.
struct EventMenu: View {
    let meeting: Meeting
    let nearby: [CalendarContext]
    let link: (CalendarContext?) -> Void

    var body: some View {
        Menu {
            ForEach(nearby, id: \.eventId) { event in
                Button {
                    link(event)
                } label: {
                    let time = event.start.formatted(date: .omitted, time: .shortened)
                    if event.eventId == meeting.calendarEventId {
                        Label("\(event.title)  \(time)", systemImage: "checkmark")
                    } else {
                        Text("\(event.title)  \(time)")
                    }
                }
            }
            if !nearby.isEmpty { Divider() }
            Button("Not a calendar event") { link(nil) }
        } label: {
            Label(meeting.calendarEventId == nil ? "No calendar event" : "Calendar event", systemImage: "calendar")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .font(.caption)
        .help("Pick the calendar event this meeting belongs to")
    }
}
