import EventKit
import OatCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator

    enum Section: Hashable {
        case meetings(folder: Int64?)
        case people
        case ask
    }

    @State private var section = Section.meetings(folder: nil)
    @State private var selectedID: Int64?
    @State private var searchText = ""
    @State private var creatingFolder = false
    @State private var newFolderName = ""
    @FocusState private var folderFieldFocused: Bool
    @State private var upcomingEvents: [EKEvent] = []

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var activeFolderID: Int64? {
        if case .meetings(let folder) = section { return folder }
        return nil
    }

    private var displayedMeetings: [Meeting] {
        if isSearching { return env.hybridSearch(searchText) }
        if let activeFolderID { return env.meetings.filter { $0.folderId == activeFolderID } }
        return env.meetings
    }

    private var activeFolderName: String {
        guard let activeFolderID, let folder = env.folders.first(where: { $0.id == activeFolderID }) else {
            return "All Meetings"
        }
        return folder.name
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onChange(of: selectedID) { _, newValue in
            // Picking a meeting leaves "Ask across meetings".
            if newValue != nil, section == .ask { section = .meetings(folder: nil) }
        }
        .onChange(of: env.pendingSelection) { _, newValue in
            if let newValue {
                section = .meetings(folder: nil)
                selectedID = newValue
                env.pendingSelection = nil
            }
        }
        .task { await setupCalendar() }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selectedID) {
            if creatingFolder {
                SwiftUI.Section("New folder") {
                    TextField("Folder name", text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .focused($folderFieldFocused)
                        .onSubmit(createFolder)
                        .onExitCommand { creatingFolder = false }
                        .onAppear { folderFieldFocused = true }
                }
            }
            if let active = recording.active {
                SwiftUI.Section("Recording") {
                    Button {
                        selectedID = active.meetingId
                    } label: {
                        HStack {
                            Image(systemName: "record.circle.fill").foregroundStyle(.red)
                            Text(active.title).lineLimit(1)
                            Spacer()
                            Button("Stop") { Task { await recording.stop() } }
                                .controlSize(.small)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if !upcomingEvents.isEmpty, !isSearching {
                SwiftUI.Section("Coming up") {
                    ForEach(upcomingEvents.prefix(5), id: \.eventIdentifier) { event in
                        Button { startMeetingFrom(event: event) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title ?? "Untitled").lineLimit(1)
                                Text(event.startDate, format: .dateTime.weekday(.abbreviated).hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Create notes for this event")
                    }
                }
            }

            SwiftUI.Section(isSearching ? "Results" : activeFolderName) {
                ForEach(displayedMeetings) { meeting in
                    MeetingRow(meeting: meeting)
                        .tag(meeting.id ?? 0)
                        .contextMenu {
                            moveMenu(for: meeting)
                            if meeting.meetingStatus == .failed, let id = meeting.id {
                                Button("Retry processing") { recording.process(meetingId: id) }
                            }
                            Button("Delete", role: .destructive) { env.deleteMeeting(meeting) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Oat")
        .searchable(text: $searchText, prompt: "Search meetings")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("All Meetings") { section = .meetings(folder: nil) }
                    if !env.folders.isEmpty {
                        Divider()
                        ForEach(env.folders) { folder in
                            Button(folder.name) { section = .meetings(folder: folder.id) }
                        }
                    }
                    Divider()
                    Button("People & Companies") { section = .people }
                    Divider()
                    Button("New Folder") {
                        newFolderName = ""
                        creatingFolder = true
                    }
                } label: {
                    Label(section == .people ? "People" : activeFolderName, systemImage: "folder")
                }
            }
            ToolbarItem {
                Button {
                    section = .ask
                    selectedID = nil
                } label: {
                    Label("Ask across meetings", systemImage: "sparkles")
                }
                .help("Ask a question across all your meetings")
            }
            ToolbarItem {
                Button {
                    if let meeting = env.createMeeting() {
                        if let activeFolderID { env.assignMeeting(meeting, folderID: activeFolderID) }
                        section = .meetings(folder: activeFolderID)
                        selectedID = meeting.id
                    }
                } label: {
                    Label("New Meeting", systemImage: "square.and.pencil")
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        detailContent
            .safeAreaInset(edge: .top) {
                if let notice = env.migrationNotice {
                    HStack {
                        Label(notice, systemImage: "info.circle").font(.callout)
                        Spacer()
                        Button("Dismiss") { env.migrationNotice = nil }.controlSize(.small)
                    }
                    .padding(10)
                    .background(.bar)
                }
            }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { env.createFolder(name: name) }
        creatingFolder = false
    }

    @ViewBuilder
    private var detailContent: some View {
        if section == .ask && selectedID == nil {
            AskAIView(viewModel: ChatViewModel(scope: .global, env: env))
        } else if section == .people {
            PeopleView { id in
                section = .meetings(folder: nil)
                selectedID = id
            }
        } else if let id = selectedID, let meeting = env.meetings.first(where: { $0.id == id }) {
            MeetingDetailView(meeting: meeting)
                .id(meeting.id)
        } else {
            ContentUnavailableView(
                "No meeting selected",
                systemImage: "doc.text",
                description: Text("Oat notices when a call starts. You can also start one from the menu bar.")
            )
        }
    }

    // MARK: - Calendar

    private func setupCalendar() async {
        if !env.calendarService.isAuthorized {
            _ = try? await env.calendarService.requestAccess()
        }
        upcomingEvents = env.calendarService.upcomingEvents(days: 7)
    }

    /// Creates notes for a calendar event, linked to it, with its attendees.
    private func startMeetingFrom(event: EKEvent) {
        let context = CalendarService.context(for: event)
        guard let meeting = env.createMeeting(title: context.title, calendarEventId: context.eventId),
              let id = meeting.id else { return }
        if let template = env.settings.settings.defaultTemplateId {
            try? env.meetingRepository.setTemplate(id, templateId: template)
        }
        let attendees = CalendarService.attendees(from: event).map { Attendee(meetingId: id, name: $0.name, email: $0.email) }
        try? env.attendeeRepository.replaceAll(for: id, attendees: attendees)
        section = .meetings(folder: nil)
        selectedID = id
    }

    // MARK: - Context menu

    @ViewBuilder
    private func moveMenu(for meeting: Meeting) -> some View {
        Menu("Move to") {
            Button("None") { env.assignMeeting(meeting, folderID: nil) }
            if !env.folders.isEmpty {
                Divider()
                ForEach(env.folders) { folder in
                    Button(folder.name) { env.assignMeeting(meeting, folderID: folder.id) }
                }
            }
        }
    }
}
