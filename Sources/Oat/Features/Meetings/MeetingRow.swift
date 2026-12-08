import OatCore
import SwiftUI

struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(meeting.startedAt, format: .dateTime.month().day().hour().minute())
                    if let app = meeting.sourceApp { Text("· \(app)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            StatusBadge(status: meeting.meetingStatus)
        }
        .padding(.vertical, 2)
    }
}
