import EventKit
import OatCore
import SwiftUI

/// The menu bar item: the O, red while recording, with the next meeting and
/// a countdown beside it in the hour before it starts.
struct MenuBarLabel: View {
    @ObservedObject var coordinator: RecordingCoordinator
    let calendar: CalendarService

    @State private var now = Date()
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            if coordinator.isRecording {
                Image(systemName: "record.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.red, .primary)
            } else {
                // The cursive O (a template image, so it follows the menu bar's
                // light or dark style); dimmed while notes are being written.
                Image("MenuBarIcon")
                    .opacity(coordinator.processing.isEmpty ? 1 : 0.5)
            }
            if !coordinator.isRecording, let next = nextTitle {
                Text(next)
            }
        }
        .onReceive(tick) { now = $0 }
    }

    private var nextTitle: String? {
        guard let event = calendar.upcomingEvents(days: 1).first(where: { $0.startDate > now.addingTimeInterval(-300) })
        else { return nil }
        return Agenda.menuBarTitle(event.title ?? "Meeting", start: event.startDate, now: now)
    }
}

/// The menu bar panel: what's next and today's schedule, start or stop,
/// recent meetings. Everything day-to-day works from here without opening
/// the main window.
struct MenuBarView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var coordinator: RecordingCoordinator
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let active = coordinator.active {
                recordingSection(active)
                    .padding(14)
                Divider()
            } else {
                // The panel stays alive between openings, so refresh on a timer.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    schedule(now: context.date)
                }
            }

            if let error = coordinator.lastError {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 14).padding(.top, 8)
            }

            if !env.meetings.isEmpty {
                sectionTitle("Recent")
                ForEach(env.meetings.prefix(3)) { meeting in
                    MenuRow(action: { open(meeting.id) }) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(meeting.title).lineLimit(1)
                                Text(meeting.startedAt, format: .dateTime.weekday().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusBadge(status: meeting.meetingStatus)
                        }
                    }
                }
                Divider().padding(.vertical, 6)
            }

            Picker("When a call starts", selection: $settings.settings.detectionMode) {
                Text("Do nothing").tag(DetectionMode.off)
                Text("Ask me").tag(DetectionMode.prompt)
                Text("Record automatically").tag(DetectionMode.automatic)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .onChange(of: settings.settings.detectionMode) { _, _ in coordinator.settingsChanged() }

            if let update = updates.available {
                Group {
                    if updater.isEnabled {
                        Button {
                            updater.checkForUpdates()
                        } label: {
                            Label("Oat \(update.version) is available. Install…", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.link)
                    } else {
                        Link(destination: update.downloadURL ?? update.pageURL) {
                            Label("Oat \(update.version) is available. Download", systemImage: "arrow.down.circle")
                        }
                    }
                }
                .font(.caption)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }

            Divider().padding(.vertical, 6)
            MenuRow(action: { open(nil) }) { Text("Open Oat") }
            MenuRow(action: newNote) { Text("New note") }
            SettingsLink {
                Text("Settings…").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(MenuRowStyle())
            MenuRow(action: { NSApp.terminate(nil) }) { Text("Quit Oat") }
                .padding(.bottom, 6)
        }
        .frame(width: 320)
    }

    // MARK: - Schedule

    @ViewBuilder
    private func schedule(now: Date) -> some View {
        let events = env.calendarService.upcomingEvents(days: 2)
        let next = events.first { $0.endDate > now }
        let rest = events.filter { $0 !== next }
        let days = Agenda.byDay(rest) { $0.startDate }
        VStack(alignment: .leading, spacing: 0) {
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    Text(next.startDate > now ? "Starts \(Agenda.countdown(to: next.startDate, from: now))" : "Happening now")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    MenuRow(inset: 0, action: { openNotes(for: next) }) {
                        EventLine(event: next, emphasized: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
            }
            Button {
                Task { await coordinator.start() }
            } label: {
                Label("Start recording", systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(14)

            ForEach(days.prefix(2)) { day in
                sectionTitle(Agenda.dayHeading(day.day, now: now))
                ForEach(day.items, id: \.eventIdentifier) { event in
                    MenuRow(action: { openNotes(for: event) }) { EventLine(event: event, emphasized: false) }
                }
            }
            Divider().padding(.vertical, 6)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    // MARK: - Recording

    @ViewBuilder
    private func recordingSection(_ active: RecordingCoordinator.ActiveRecording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(active.title).font(.headline).lineLimit(1)
                Spacer()
                TimelineView(.periodic(from: active.startedAt, by: 1)) { context in
                    Text(Duration.seconds(context.date.timeIntervalSince(active.startedAt)),
                         format: .time(pattern: .hourMinuteSecond))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            AudioLevelView(micLevel: coordinator.micLevel, systemLevel: coordinator.systemLevel)
            if let warning = coordinator.systemAudioWarning {
                SystemAudioWarning(text: warning)
            }
            if let last = coordinator.liveSegments.last {
                Text(last.text).font(.caption).lineLimit(2).foregroundStyle(.secondary)
            }
            HStack {
                Button("Stop") { Task { await coordinator.stop() } }
                    .keyboardShortcut(.defaultAction)
                Button("Open notes") { open(active.meetingId) }
            }
        }
    }

    // MARK: - Actions

    private func open(_ meetingId: Int64?) {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        if let meetingId { env.pendingSelection = meetingId }
    }

    private func openNotes(for event: EKEvent) {
        if let id = env.createMeeting(from: event) { open(id) }
    }

    private func newNote() {
        if let meeting = env.createMeeting() { open(meeting.id) }
    }
}

/// An event's title, then its time and place, in the menu bar panel.
private struct EventLine: View {
    let event: EKEvent
    let emphasized: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(event.title ?? "Untitled").font(emphasized ? .headline : .body).lineLimit(1)
            Text([(event.startDate..<event.endDate).formatted(date: .omitted, time: .shortened), event.location]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// A full-width row in the panel that highlights on hover, like a menu item.
private struct MenuRow<Content: View>: View {
    var inset: CGFloat = 14
    let action: () -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        Button(action: action) {
            label().frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(MenuRowStyle(inset: inset))
    }
}

private struct MenuRowStyle: ButtonStyle {
    var inset: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, inset: inset)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        let inset: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, inset == 0 ? 6 : 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(hovering || configuration.isPressed ? Color.primary.opacity(0.08) : .clear)
                )
                .padding(.horizontal, inset == 0 ? -6 : 6)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Small coloured label for a meeting that isn't simply "ready".
struct StatusBadge: View {
    let status: MeetingStatus

    var body: some View {
        switch status {
        case .recording:
            Label("Recording", systemImage: "record.circle").labelStyle(.iconOnly).foregroundStyle(.red)
        case .processing:
            ProgressView().controlSize(.mini)
        case .failed:
            Label("Failed", systemImage: "exclamationmark.triangle.fill").labelStyle(.iconOnly).foregroundStyle(.orange)
        case .ready:
            EmptyView()
        }
    }
}

/// Shown while recording without system audio: says why "Them" is silent and
/// opens the privacy pane that fixes it.
struct SystemAudioWarning: View {
    let text: String

    static let settingsURL = URL(string:
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(text, systemImage: "speaker.slash.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Privacy Settings") { NSWorkspace.shared.open(Self.settingsURL) }
                .controlSize(.small)
        }
    }
}
