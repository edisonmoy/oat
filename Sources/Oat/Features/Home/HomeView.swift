import EventKit
import OatCore
import SwiftUI

/// Home: what's coming up on the calendar, then past meetings by day, with
/// "Ask anything" floating at the bottom. A folder shows the same list,
/// filtered, without the calendar.
struct HomeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator

    var folder: Folder?
    var searchText = ""
    let open: (Int64) -> Void
    let ask: (ChatRequest) -> Void

    @State private var events: [EKEvent] = []
    @State private var dayPage = 0
    @State private var attendees: [Int64: [String]] = [:]
    @State private var recipe: Template?

    private static let daysPerPage = 3

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private var meetings: [Meeting] {
        if isSearching { return env.hybridSearch(searchText) }
        if let id = folder?.id { return env.meetings.filter { $0.folderId == id } }
        return env.meetings
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let active = recording.active {
                    RecordingCard(active: active, open: { open(active.meetingId) })
                }
                if isSearching {
                    pageTitle("Results for “\(searchText)”")
                } else if let folder {
                    pageTitle(folder.name)
                } else {
                    comingUp
                }
                meetingList
            }
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 110)
            .oatColumn()
        }
        .background(Color.oatPaper)
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                BottomFade()
                AskBar(recipe: recipe?.name, onSubmit: { ask(.question($0)) }, onRecipe: recipeAction)
                    .frame(maxWidth: .infinity)
                    .background(Color.oatPaper)
            }
        }
        .task { await refreshForever() }
        .task(id: env.meetings) { attendees = env.attendeeNames() }
    }

    private var recipeAction: (() -> Void)? {
        guard let recipe else { return nil }
        return { ask(.recipe(recipe)) }
    }

    private func pageTitle(_ text: String) -> some View {
        Text(text).font(.oatDisplay(34)).lineLimit(2)
    }

    // MARK: - Coming up

    @ViewBuilder
    private var comingUp: some View {
        let days = Agenda.byDay(events) { $0.startDate }
        let pages = max(1, Int((Double(days.count) / Double(Self.daysPerPage)).rounded(.up)))
        let page = min(dayPage, pages - 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                pageTitle("Coming up")
                Spacer()
                if pages > 1 {
                    Button { dayPage = page - 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                    Button { dayPage = page + 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= pages - 1)
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            if !env.calendarService.isAuthorized {
                CalendarPrompt { Task { await refresh(requesting: true) } }
            } else if days.isEmpty {
                Text("Nothing on your calendar this week.")
                    .foregroundStyle(.secondary)
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .oatCard()
            } else {
                let shown = days.dropFirst(page * Self.daysPerPage).prefix(Self.daysPerPage)
                VStack(spacing: 0) {
                    ForEach(shown) { group in
                        if group.id != shown.first?.id { DashedDivider() }
                        DayEvents(day: group.day, events: group.items) { event in
                            if let id = env.createMeeting(from: event) { open(id) }
                        }
                    }
                }
                .oatCard(radius: 20)
            }
        }
    }

    // MARK: - Meetings

    @ViewBuilder
    private var meetingList: some View {
        let groups = Agenda.byDay(meetings) { $0.startedAt }
        if groups.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(isSearching ? "No meetings match." : "No meetings yet")
                    .font(.oatDisplay(20))
                Text(isSearching ? "Try other words; search also finds meetings by meaning."
                                 : "Oat notices when a call starts and takes notes. You can also start one with ⌘N.")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } else {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Agenda.dayHeading(group.day, now: Date()))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 4)
                        ForEach(group.items) { meeting in
                            HomeMeetingRow(meeting: meeting, people: attendees[meeting.id ?? 0] ?? []) {
                                if let id = meeting.id { open(id) }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Calendar

    private func refreshForever() async {
        await refresh(requesting: false)
        let recipes = (try? env.templateRepository.all(kind: .recipe)) ?? []
        recipe = recipes.first { $0.name == "Action items" } ?? recipes.first
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(300))
            events = env.calendarService.upcomingEvents(days: 14)
        }
    }

    private func refresh(requesting: Bool) async {
        if requesting, !env.calendarService.isAuthorized {
            _ = try? await env.calendarService.requestAccess()
        }
        events = env.calendarService.upcomingEvents(days: 14)
    }
}

// MARK: - Pieces

/// One day in the "Coming up" card: a large date on the left, events on the right.
private struct DayEvents: View {
    let day: Date
    let events: [EKEvent]
    let pick: (EKEvent) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(day, format: .dateTime.day())
                    .font(.oatDisplay(40))
                    .frame(minWidth: 44, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(day, format: .dateTime.month(.wide)).font(.callout.weight(.medium))
                        if Calendar.current.isDateInToday(day) {
                            Circle().fill(Color.red.opacity(0.8)).frame(width: 6, height: 6)
                        }
                    }
                    Text(day, format: .dateTime.weekday(.abbreviated)).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .frame(width: 230, alignment: .leading)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(events, id: \.eventIdentifier) { event in
                    Button { pick(event) } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2).fill(Color.oatEventBar).frame(width: 3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title ?? "Untitled").font(.system(size: 15)).lineLimit(1)
                                Text((event.startDate..<event.endDate).formatted(date: .omitted, time: .shortened))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.hoverRow)
                    .help("Open notes for this event")
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
    }
}

private struct DashedDivider: View {
    var body: some View {
        Line()
            .stroke(Color.oatHairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: 0, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

private struct CalendarPrompt: View {
    let connect: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "calendar").font(.title2).foregroundStyle(Color.oat)
            VStack(alignment: .leading, spacing: 2) {
                Text("See what's coming up").font(.headline)
                Text("Oat names meetings after calendar events and lists who was there.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Connect calendar", action: connect).buttonStyle(.pill)
        }
        .padding(20)
        .oatCard()
    }
}

/// A past meeting: tile, title, who was there, and the time.
private struct HomeMeetingRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator
    let meeting: Meeting
    let people: [String]
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                MeetingTile(title: people.first ?? meeting.title, symbol: people.isEmpty ? "doc.text" : nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                    Text(Agenda.people(people)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                StatusBadge(status: meeting.meetingStatus)
                Text(meeting.startedAt, format: .dateTime.hour().minute())
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.hoverRow)
        .contextMenu {
            Menu("Move to") {
                Button("No folder") { env.assignMeeting(meeting, folderID: nil) }
                if !env.folders.isEmpty { Divider() }
                ForEach(env.folders) { folder in
                    Button(folder.name) { env.assignMeeting(meeting, folderID: folder.id) }
                }
            }
            if meeting.meetingStatus == .failed, let id = meeting.id {
                Button("Retry processing") { recording.process(meetingId: id) }
            }
            Divider()
            Button("Delete", role: .destructive) { env.deleteMeeting(meeting) }
        }
    }
}

/// Shown at the top of Home while a meeting records.
struct RecordingCard: View {
    @EnvironmentObject private var recording: RecordingCoordinator
    let active: RecordingCoordinator.ActiveRecording
    let open: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(.red).frame(width: 9, height: 9)
                .shadow(color: .red.opacity(0.5), radius: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(active.title).font(.headline).lineLimit(1)
                TimelineView(.periodic(from: active.startedAt, by: 1)) { context in
                    Text("Recording · ") + Text(Duration.seconds(context.date.timeIntervalSince(active.startedAt)),
                                                format: .time(pattern: .hourMinuteSecond))
                }
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open notes", action: open).buttonStyle(.pill)
            Button("Stop") { Task { await recording.stop() } }.buttonStyle(.pillProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .oatCard()
    }
}
