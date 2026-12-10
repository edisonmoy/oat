import AppKit
import OatCore
import SwiftUI

/// One meeting: a serif title, a row of pills (notes or transcript, calendar
/// event and people, folder, record), then the notes or transcript in a
/// reading column, with "Ask anything" floating below. Ask and Insights open
/// in the inspector on the right.
struct MeetingDetailView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator
    let meeting: Meeting

    enum SideTab: String, CaseIterable { case ask = "Ask", insights = "Insights" }

    @State private var title = ""
    @State private var rawNote = ""
    @State private var enhancedNote = ""
    @State private var hasEnhanced = false
    @State private var mode = NotesMode.notes
    @State private var notesTab = NotesTab.mine
    @State private var sideTab = SideTab.ask
    @State private var showingInspector = false
    @State private var askRequest: ChatRequest?
    @State private var askSession = UUID()
    @State private var segments: [TranscriptSegmentRecord] = []
    @State private var attendees: [Attendee] = []
    @State private var insight: MeetingInsight?
    @State private var templates: [Template] = []
    @State private var recipe: Template?
    @State private var templateId: Int64?
    @State private var enhancing = false
    @State private var message: String?
    @State private var nearbyEvents: [CalendarContext] = []

    private var id: Int64 { meeting.id ?? 0 }
    private var isRecordingThis: Bool { recording.active?.meetingId == meeting.id }
    private var isProcessing: Bool { meeting.meetingStatus == .processing || recording.processing.contains(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 32)
                .padding(.top, 20)
                .oatColumn()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .overlay(alignment: .bottom) {
            if let message {
                Toast(text: message) { self.message = nil }
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .inspector(isPresented: $showingInspector) {
            inspector.inspectorColumnWidth(min: 280, ideal: 340, max: 460)
        }
        // The page shows the title large; the window bar stays quiet.
        .navigationTitle("")
        .toolbar { toolbar }
        .task(id: meeting.id) {
            load()
            if Screenshot.page == "transcript" { mode = .transcript }
        }
        // The pipeline writes in the background: reload when it finishes.
        .onChange(of: meeting.status) { _, _ in load(keepEdits: true) }
        .onChange(of: meeting.updatedAt) { _, _ in load(keepEdits: true) }
        .onChange(of: rawNote) { _, _ in saveRawNote() }
        .onChange(of: enhancedNote) { _, _ in saveEnhancedNote() }
        .onDisappear {
            saveTitle()
            saveRawNote()
        }
        .animation(.easeOut(duration: 0.2), value: message)
        .task(id: message) {
            // Results fade on their own; nothing waits for a click.
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            message = nil
        }
    }

    private var recipeAction: (() -> Void)? {
        guard let recipe else { return nil }
        return { ask(.recipe(recipe)) }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Meeting title", text: $title, axis: .vertical)
                .font(.oatDisplay(34))
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .onSubmit(saveTitle)

            HStack(spacing: 8) {
                NotesModeSwitch(mode: $mode, notesTab: $notesTab, templateId: $templateId, templates: templates,
                                hasEnhanced: hasEnhanced, enhancing: enhancing,
                                canEnhance: !(enhancing || isRecordingThis || isProcessing), enhance: enhance)
                    .onChange(of: templateId) { _, newValue in
                        try? env.meetingRepository.setTemplate(id, templateId: newValue)
                    }
                EventMenu(meeting: meeting, attendees: attendees, nearby: nearbyEvents, link: linkEvent)
                    .onAppear { nearbyEvents = env.calendarService.nearbyContexts(at: meeting.startedAt) }
                FolderMenu(meeting: meeting)
                Spacer(minLength: 8)
                recordButton
            }

            statusBanner
            if isRecordingThis {
                AudioLevelView(micLevel: recording.micLevel, systemLevel: recording.systemLevel)
                    .frame(maxWidth: 360)
                if let warning = recording.systemAudioWarning {
                    SystemAudioWarning(text: warning)
                }
            }
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var recordButton: some View {
        if isRecordingThis {
            Button { Task { await recording.toggle(meetingId: nil) } } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(.pillProminent)
            .help("Stop recording")
        } else {
            Button { Task { await recording.toggle(meetingId: meeting.id) } } label: {
                if segments.isEmpty {
                    Label("Record", systemImage: "record.circle")
                } else {
                    Text("Resume")
                }
            }
            .buttonStyle(.pill)
            .disabled(recording.isRecording)
            .help("Record your mic and the call's audio")
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if isRecordingThis {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 7, height: 7)
                Text("Recording — Oat stops when the call ends")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        } else if isProcessing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing and writing your notes…")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        } else if meeting.meetingStatus == .failed {
            HStack(alignment: .top) {
                Label(meeting.processingError ?? "Processing failed.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Button("Retry") { recording.process(meetingId: id) }.buttonStyle(.pill)
            }
            .font(.callout)
            .padding(12)
            .oatCard(radius: 12)
        } else if let warning = meeting.processingError, !warning.isEmpty {
            Label(warning, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }

    // MARK: - Notes and transcript

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .notes:
            notesEditor
        case .transcript:
            transcript
        }
    }

    private var notesEditor: some View {
        Group {
            if notesTab == .enhanced && hasEnhanced {
                TextEditor(text: $enhancedNote)
            } else {
                TextEditor(text: $rawNote)
                    .overlay(alignment: .topLeading) {
                        if rawNote.isEmpty {
                            Text("Write notes… After the call, Oat turns them and the transcript into full notes.")
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .font(.system(size: 15))
        .lineSpacing(5)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .contentMargins(.bottom, 100, for: .scrollContent)
        .padding(.horizontal, 27)
        .frame(maxWidth: OatLayout.column)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var transcript: some View {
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
    }

    // MARK: - Inspector

    private var inspector: some View {
        VStack(spacing: 0) {
            Picker("", selection: $sideTab) {
                ForEach(SideTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            switch sideTab {
            case .ask:
                AskAIView(viewModel: ChatViewModel(scope: .meeting(meeting), env: env),
                          showsHeader: false, initialRequest: askRequest)
                    .id(askSession)
            case .insights:
                InsightsView(insight: insight)
            }
        }
    }

    private func ask(_ request: ChatRequest) {
        askRequest = request
        askSession = UUID()
        sideTab = .ask
        showingInspector = true
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Menu {
                Button("Copy as Markdown") { copyMarkdown() }
                Button("Save Markdown to Downloads") { export(.markdown) }
                Button("Save PDF to Downloads") { export(.pdf) }
                Divider()
                Button("Send to integrations now") { pushOutputs() }
                Button("Create share link") { createShareLink() }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .help("Copy, export or share these notes")
        }
        ToolbarItem {
            Button {
                showingInspector.toggle()
            } label: {
                Label("Ask and insights", systemImage: "sidebar.right")
            }
            .help("Ask about this meeting, and see talk time and action items")
        }
    }

    private func linkEvent(_ event: CalendarContext?) {
        saveRawNote()
        env.linkEvent(id, to: event)
        title = event?.title ?? title
        attendees = (try? env.attendeeRepository.forMeeting(id)) ?? []
        message = event.map { "Linked to \($0.title)" } ?? "Unlinked from the calendar"
    }

    // MARK: - Load / save

    private func load(keepEdits: Bool = false) {
        guard meeting.id != nil else { return }
        if !keepEdits {
            title = meeting.title
            rawNote = (try? env.noteRepository.rawNote(for: id).contentMarkdown) ?? ""
            templateId = meeting.templateId
            templates = (try? env.templateRepository.all(kind: .template)) ?? []
            let recipes = (try? env.templateRepository.all(kind: .recipe)) ?? []
            recipe = recipes.first { $0.name == "Follow-up email" } ?? recipes.first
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
                mode = .notes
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
        message = "Copied as Markdown"
    }

    private func export(_ format: ExportCoordinator.Format) {
        message = ExportCoordinator().export(meeting: meeting, env: env, as: format)
    }

    private func pushOutputs() {
        Task { message = await MeetingActions(env: env, meetingId: id).pushOutputs() }
    }

    private func createShareLink() {
        Task { message = await MeetingActions(env: env, meetingId: id).createShareLink() }
    }
}
