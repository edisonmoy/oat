import OatCore
import SwiftUI

/// The menu bar icon: a waveform, red while recording.
struct MenuBarLabel: View {
    @ObservedObject var coordinator: RecordingCoordinator

    var body: some View {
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
    }
}

/// The menu bar panel: start/stop, what's happening now, recent meetings.
/// Everything day-to-day works from here without opening the main window.
struct MenuBarView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var coordinator: RecordingCoordinator
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let active = coordinator.active {
                recordingSection(active)
            } else {
                Button {
                    Task { await coordinator.start() }
                } label: {
                    Label("Start recording", systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                // The panel stays alive between openings, so re-match on a
                // timer instead of once; same matching as recording uses.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    if let event = env.calendarService.currentContext(at: context.date,
                                                                      windowTitles: WindowTitles.all()) {
                        Text("Now: \(event.title) · \((event.start..<event.end).formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let error = coordinator.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            Divider()
            Text("Recent").font(.caption).foregroundStyle(.secondary)
            ForEach(env.meetings.prefix(5)) { meeting in
                Button {
                    open(meeting.id)
                } label: {
                    HStack {
                        Text(meeting.title).lineLimit(1)
                        Spacer()
                        StatusBadge(status: meeting.meetingStatus)
                    }
                }
                .buttonStyle(.plain)
            }

            Divider()
            Picker("When a call starts", selection: $settings.settings.detectionMode) {
                Text("Do nothing").tag(DetectionMode.off)
                Text("Ask me").tag(DetectionMode.prompt)
                Text("Record automatically").tag(DetectionMode.automatic)
            }
            .onChange(of: settings.settings.detectionMode) { _, _ in coordinator.settingsChanged() }

            if let update = updates.available {
                if updater.isEnabled {
                    Button {
                        updater.checkForUpdates()
                    } label: {
                        Label("Oat \(update.version) is available. Install…", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                } else {
                    Link(destination: update.downloadURL ?? update.pageURL) {
                        Label("Oat \(update.version) is available. Download", systemImage: "arrow.down.circle")
                    }
                    .font(.caption)
                }
            }

            HStack {
                Button("Open Oat") { open(nil) }
                Spacer()
                SettingsLink { Text("Settings…") }
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    @ViewBuilder
    private func recordingSection(_ active: RecordingCoordinator.ActiveRecording) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(active.title).font(.headline).lineLimit(1)
            }
            TimelineView(.periodic(from: active.startedAt, by: 1)) { context in
                Text(Duration.seconds(context.date.timeIntervalSince(active.startedAt)),
                     format: .time(pattern: .hourMinuteSecond))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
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

    private func open(_ meetingId: Int64?) {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        if let meetingId { env.pendingSelection = meetingId }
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
