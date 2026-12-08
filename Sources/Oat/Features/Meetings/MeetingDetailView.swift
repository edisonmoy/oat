import AppKit
import OatCore
import SwiftUI

struct MeetingDetailView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator
    let meeting: Meeting

    enum NotesTab: String, CaseIterable { case enhanced = "Enhanced", mine = "My notes" }
    enum SideTab: String, CaseIterable { case transcript = "Transcript", insights = "Insights" }

    @State private var title = ""
    @State private var rawNote = ""
    @State private var enhancedNote = ""
    @State private var hasEnhanced = false
    @State private var notesTab = NotesTab.mine
    @State private var sideTab = SideTab.transcript
    @State private var showingSide = true
    @State private var segments: [TranscriptSegmentRecord] = []
    @State private var attendees: [Attendee] = []
    @State private var insight: MeetingInsight?
    @State private var templates: [Template] = []
    @State private var templateId: Int64?
    @State private var enhancing = false
    @State private var showingAskAI = false
    @State private var message: String?

    private var id: Int64 { meeting.id ?? 0 }
    private var isRecordingThis: Bool { recording.active?.meetingId == meeting.id }
    private var isProcessing: Bool { meeting.meetingStatus == .processing || recording.processing.contains(id) }

    var body: some View {
        HSplitView {
            notesPane
                .frame(minWidth: 380)
            if showingSide {
                sidePane
                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
            }
        }
        .task(id: meeting.id) { load() }
        // The pipeline writes in the background: reload when it finishes.
        .onChange(of: meeting.status) { _, _ in load(keepEdits: true) }
        .onChange(of: meeting.updatedAt) { _, _ in load(keepEdits: true) }
        .onChange(of: rawNote) { _, _ in saveRawNote() }
        .onChange(of: enhancedNote) { _, _ in saveEnhancedNote() }
        .onDisappear {
            saveTitle()
            saveRawNote()
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showingAskAI) {
            AskAIView(viewModel: ChatViewModel(scope: .meeting(meeting), env: env))
        }
        .alert("Oat", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Notes

    private var notesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Meeting title", text: $title)
                .font(.largeTitle.bold())
                .textFieldStyle(.plain)
                .padding(.horizontal)
                .padding(.top)
                .onSubmit(saveTitle)

            HStack(spacing: 6) {
                Text(meeting.startedAt, format: .dateTime.weekday().month().day().hour().minute())
                if let duration = meeting.duration, duration > 0 {
                    Text("· \(Int((duration / 60).rounded())) min")
                }
                if let app = meeting.sourceApp { Text("· \(app)") }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .padding(.top, 2)

            if !attendees.isEmpty {
                Text(attendees.map(\.name).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal)
                    .padding(.top, 2)
            }

            statusBanner
                .padding(.horizontal)
                .padding(.top, 8)

            if isRecordingThis {
                AudioLevelView(micLevel: recording.micLevel, systemLevel: recording.systemLevel)
                    .padding(.horizontal)
                    .padding(.top, 6)
                if let warning = recording.systemAudioWarning {
                    Text(warning).font(.caption).foregroundStyle(.orange).padding(.horizontal)
                }
            }

            HStack {
                Picker("", selection: $notesTab) {
                    ForEach(NotesTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                .disabled(!hasEnhanced)
                Spacer()
                Picker("Template", selection: $templateId) {
                    Text("Default").tag(Int64?.none)
                    ForEach(templates) { template in
                        Text(template.name).tag(template.id)
                    }
                }
                .frame(width: 220)
                .onChange(of: templateId) { _, newValue in
                    try? env.meetingRepository.setTemplate(id, templateId: newValue)
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Divider().padding(.top, 8)

            if notesTab == .enhanced && hasEnhanced {
                TextEditor(text: $enhancedNote)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 12)
            } else {
                TextEditor(text: $rawNote)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 12)
                    .overlay(alignment: .topLeading) {
                        if rawNote.isEmpty {
                            Text("Jot down anything. After the call, Oat writes full notes from these and the transcript.")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 17)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if isRecordingThis {
            Label("Recording — Oat stops when the call ends", systemImage: "record.circle.fill")
                .font(.callout)
                .foregroundStyle(.red)
        } else if isProcessing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Transcribing and writing your notes…").font(.callout).foregroundStyle(.secondary)
            }
        } else if meeting.meetingStatus == .failed {
            HStack(alignment: .top) {
                Label(meeting.processingError ?? "Processing failed.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                Spacer()
                Button("Retry") { recording.process(meetingId: id) }
            }
        } else if let warning = meeting.processingError, !warning.isEmpty {
            Label(warning, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }

    // MARK: - Side pane

    private var sidePane: some View {
        VStack(spacing: 0) {
            Picker("", selection: $sideTab) {
                ForEach(SideTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            Divider()
            switch sideTab {
            case .transcript:
                if isRecordingThis {
                    if recording.liveSegments.isEmpty {
                        ContentUnavailableView("Listening…", systemImage: "waveform",
                                               description: Text("A rough live transcript appears here as people speak."))
                    } else {
                        TranscriptView(liveSegments: recording.liveSegments)
                    }
                } else if segments.isEmpty {
                    ContentUnavailableView("No transcript", systemImage: "waveform",
                                           description: Text("Record a meeting to get a transcript."))
                } else {
                    TranscriptView(segments: segments)
                }
            case .insights:
                InsightsView(insight: insight)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button {
                Task { await recording.toggle(meetingId: isRecordingThis ? nil : meeting.id) }
            } label: {
                if isRecordingThis {
                    Label("Stop", systemImage: "stop.circle.fill").foregroundStyle(.red)
                } else {
                    Label(segments.isEmpty ? "Record" : "Resume recording", systemImage: "record.circle")
                }
            }
            .disabled(recording.isRecording && !isRecordingThis)
            .help(isRecordingThis ? "Stop recording" : "Record your mic and the call's audio")
        }
        ToolbarItem {
            Button(action: enhance) {
                if enhancing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Enhance", systemImage: "wand.and.stars")
                }
            }
            .disabled(enhancing || isRecordingThis || isProcessing)
            .help("Write full notes from your notes and the transcript with the selected template")
        }
        ToolbarItem {
            Button { showingAskAI = true } label: {
                Label("Ask AI", systemImage: "sparkles")
            }
            .help("Ask about this meeting, or run a recipe")
        }
        ToolbarItem {
            Menu {
                Button("Copy as Markdown") { copyMarkdown() }
                Button("Export…") { Task { await ExportCoordinator().export(meeting: meeting, env: env) } }
                Divider()
                Button("Send to integrations now") { pushOutputs() }
                Button("Create share link") { createShareLink() }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        ToolbarItem {
            Toggle(isOn: $showingSide) {
                Label("Transcript", systemImage: "sidebar.right")
            }
            .toggleStyle(.button)
        }
    }

    // MARK: - Load / save

    private func load(keepEdits: Bool = false) {
        guard meeting.id != nil else { return }
        if !keepEdits {
            title = meeting.title
            rawNote = (try? env.noteRepository.rawNote(for: id).contentMarkdown) ?? ""
            templateId = meeting.templateId
            templates = (try? env.templateRepository.all(kind: .template)) ?? []
        }
        let enhanced = (try? env.noteRepository.enhancedNote(for: id))?.contentMarkdown
        if let enhanced, enhanced != enhancedNote {
            enhancedNote = enhanced
            if !hasEnhanced { notesTab = .enhanced }
        }
        hasEnhanced = enhanced != nil
        segments = (try? env.transcriptRepository.forMeeting(id)) ?? []
        attendees = (try? env.attendeeRepository.forMeeting(id)) ?? []
        insight = try? env.insightRepository.forMeeting(id)
    }

    private func saveTitle() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meeting.id != nil, trimmed != meeting.title else { return }
        try? env.meetingRepository.updateTitle(id, title: trimmed.isEmpty ? "Untitled meeting" : trimmed)
    }

    private func saveRawNote() {
        guard meeting.id != nil else { return }
        let stored = (try? env.noteRepository.note(for: id, kind: .raw))?.contentMarkdown ?? ""
        if stored != rawNote { try? env.noteRepository.saveRawNote(meetingId: id, markdown: rawNote) }
    }

    private func saveEnhancedNote() {
        guard meeting.id != nil, hasEnhanced else { return }
        let stored = (try? env.noteRepository.enhancedNote(for: id))?.contentMarkdown
        if stored != enhancedNote { try? env.noteRepository.saveEnhancedNote(meetingId: id, markdown: enhancedNote) }
    }

    // MARK: - Actions

    private func enhance() {
        saveRawNote()
        enhancing = true
        let engine = env.noteEngine()
        let notes = rawNote
        let transcript = TranscriptFormatter.text(segments)
        let template = templateId.flatMap { try? env.templateRepository.find($0) }
        Task {
            do {
                let result = try await engine.enhance(rawNotes: notes, transcript: transcript, template: template)
                try env.noteRepository.saveEnhancedNote(meetingId: id, markdown: result)
                enhancedNote = result
                hasEnhanced = true
                notesTab = .enhanced
            } catch {
                message = MeetingProcessor.describe(error)
            }
            enhancing = false
        }
    }

    private func markdown() -> String? {
        guard let snapshot = try? MeetingSnapshot.load(meetingId: id, from: env.database) else { return nil }
        return snapshot.markdown
    }

    private func copyMarkdown() {
        guard let text = markdown() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func pushOutputs() {
        let targets = env.settings.settings.outputTargets(secrets: KeychainStore.secrets())
        guard !targets.isEmpty else {
            message = "No integrations are set up. Add Slack, Notion, a webhook or a Markdown folder in Settings › Integrations."
            return
        }
        guard let snapshot = try? MeetingSnapshot.load(meetingId: id, from: env.database) else { return }
        Task {
            let logs = await OutputDispatcher(targets: targets, log: env.outputLogRepository)
                .push(meetingId: id, snapshot: snapshot)
            message = logs.map { "\($0.target): \($0.status == "ok" ? "sent" : ($0.detail ?? "failed"))" }
                .joined(separator: "\n")
        }
    }

    private func createShareLink() {
        guard let sync = env.settings.settings.syncClient(secrets: KeychainStore.secrets(), database: env.database) else {
            message = "Share links need an Oat Cloud server. Set one up in Settings › Cloud."
            return
        }
        Task {
            do {
                let url = try await sync.share(meetingId: id)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                message = "Link copied: \(url.absoluteString)"
            } catch {
                message = "Couldn't create a link: \(MeetingProcessor.describe(error))"
            }
        }
    }
}
