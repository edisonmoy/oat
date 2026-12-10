import OatCore
import SwiftUI

/// The date-and-people pill on a meeting ("📅 Dec 4  👥 4"). It lists who
/// was there and which calendar event this is, and fixes a wrong guess in
/// one click.
struct EventMenu: View {
    let meeting: Meeting
    let attendees: [Attendee]
    let nearby: [CalendarContext]
    let link: (CalendarContext?) -> Void

    var body: some View {
        Menu {
            if !attendees.isEmpty {
                Section("People") {
                    ForEach(attendees, id: \.self) { attendee in
                        Text(attendee.email.map { "\(attendee.name)  \($0)" } ?? attendee.name)
                    }
                }
            }
            Section("Calendar event") {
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
                Button("Not a calendar event") { link(nil) }
            }
        } label: {
            Label(labelText, systemImage: meeting.calendarEventId == nil ? "calendar.badge.plus" : "calendar")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.oatCard, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.oatHairline))
        .help(helpText)
    }

    private var labelText: String {
        let day = meeting.startedAt.formatted(.dateTime.month(.abbreviated).day())
        switch attendees.count {
        case 0: return day
        case 1: return "\(day)  ·  1 person"
        default: return "\(day)  ·  \(attendees.count) people"
        }
    }

    private var helpText: String {
        let when = meeting.startedAt.formatted(date: .complete, time: .shortened)
        guard !attendees.isEmpty else { return "\(when). Pick the calendar event this meeting belongs to." }
        return "\(when) with \(Agenda.people(attendees.map(\.name)))"
    }
}

// MARK: - Notes or transcript

enum NotesMode { case notes, transcript }
enum NotesTab: String, CaseIterable { case enhanced = "Enhanced", mine = "My notes" }

/// Notes ✦ | ❝ Transcript, in one capsule. The notes side is a menu for
/// which notes to show, the template, and writing them again.
struct NotesModeSwitch: View {
    @Binding var mode: NotesMode
    @Binding var notesTab: NotesTab
    @Binding var templateId: Int64?
    let templates: [Template]
    let hasEnhanced: Bool
    let enhancing: Bool
    let canEnhance: Bool
    let enhance: () -> Void

    private var showsEnhanced: Bool { notesTab == .enhanced && hasEnhanced }

    var body: some View {
        HStack(spacing: 2) {
            if mode == .notes {
                Menu {
                    Picker("Show", selection: $notesTab) {
                        Label("Enhanced notes", systemImage: "sparkles").tag(NotesTab.enhanced)
                        Label("My notes", systemImage: "pencil").tag(NotesTab.mine)
                    }
                    .pickerStyle(.inline)
                    .disabled(!hasEnhanced)
                    Divider()
                    Picker("Template", selection: $templateId) {
                        Text("Default").tag(Int64?.none)
                        ForEach(templates) { template in
                            Text(template.name).tag(template.id)
                        }
                    }
                    Button(hasEnhanced ? "Write notes again" : "Write enhanced notes", action: enhance)
                        .disabled(!canEnhance)
                } label: {
                    Label(showsEnhanced ? "Enhanced" : "My notes", systemImage: showsEnhanced ? "sparkles" : "pencil")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .modifier(SelectedSegment())
                Button { mode = .transcript } label: {
                    Image(systemName: "quote.opening").frame(width: 30, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Transcript")
            } else {
                Button { mode = .notes } label: {
                    Image(systemName: "sparkles").frame(width: 30, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Notes")
                Label("Transcript", systemImage: "quote.opening")
                    .modifier(SelectedSegment())
            }
        }
        .font(.callout)
        .padding(2)
        .background(Color.primary.opacity(0.05), in: Capsule())
        .overlay(alignment: .topTrailing) {
            if enhancing {
                ProgressView().controlSize(.mini).offset(x: 6, y: -6)
            }
        }
    }

    private struct SelectedSegment: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.oatCard, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.oatHairline))
        }
    }
}

// MARK: - Folder

/// The folder pill: which folder the meeting is in, and moving it.
struct FolderMenu: View {
    @EnvironmentObject private var env: AppEnvironment
    let meeting: Meeting

    var body: some View {
        let folder = env.folders.first { $0.id == meeting.folderId }
        Menu {
            Button("No folder") { env.assignMeeting(meeting, folderID: nil) }
            if !env.folders.isEmpty { Divider() }
            ForEach(env.folders) { item in
                Button {
                    env.assignMeeting(meeting, folderID: item.id)
                } label: {
                    if item.id == meeting.folderId {
                        Label(item.name, systemImage: "checkmark")
                    } else {
                        Text(item.name)
                    }
                }
            }
        } label: {
            Label(folder?.name ?? "Folder", systemImage: folder == nil ? "folder.badge.plus" : "folder")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.oatCard, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.oatHairline))
        .help("Move to a folder")
    }
}
