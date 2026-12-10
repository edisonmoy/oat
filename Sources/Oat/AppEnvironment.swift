import Combine
import EventKit
import Foundation
import GRDB
import OatCore

/// Root object graph: the shared database, repositories, services, settings
/// and the recording coordinator. Lists of meetings and folders are kept live
/// with `ValueObservation`, so changes made by the background pipeline (or
/// `oatctl`) show up straight away.
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var folders: [Folder] = []
    /// A meeting the UI should select (New Meeting command, recording started).
    @Published var pendingSelection: Int64?
    /// Shown once after moving data out of the old sandbox container.
    @Published var migrationNotice: String?

    let root: URL
    let database: AppDatabase
    let settings: SettingsStore

    let meetingRepository: MeetingRepository
    let noteRepository: NoteRepository
    let folderRepository: FolderRepository
    let templateRepository: TemplateRepository
    let searchRepository: SearchRepository
    let recordingRepository: RecordingRepository
    let transcriptRepository: TranscriptRepository
    let attendeeRepository: AttendeeRepository
    let embeddingRepository: EmbeddingRepository
    let chatRepository: ChatRepository
    let insightRepository: InsightRepository
    let outputLogRepository: OutputLogRepository
    let library: MeetingLibrary

    let transcriber: WhisperTranscriber
    let calendarService: CalendarService
    let embedder: any Embedder
    let semanticSearchRepository: SemanticSearchRepository

    private(set) lazy var recording = RecordingCoordinator(env: self)
    let updates = UpdateChecker()
    let updater = AppUpdater()

    private var meetingsObservation: AnyDatabaseCancellable?
    private var foldersObservation: AnyDatabaseCancellable?

    init(root: URL = OatPaths.root(), settings: SettingsStore? = nil) {
        self.root = root
        self.settings = settings ?? SettingsStore()
        // Copy data out of the old sandbox container once; a failure leaves it there.
        let legacy = OatPaths.legacySandboxRoot(home: FileManager.default.homeDirectoryForCurrentUser)
        let moved = try? LegacyMigration.run(from: legacy, to: root)
        do {
            database = try AppDatabase.openShared(at: OatPaths.databaseURL(root: root))
        } catch {
            fatalError("Couldn't open the Oat database at \(root.path): \(error)")
        }

        meetingRepository = MeetingRepository(database: database)
        noteRepository = NoteRepository(database: database)
        folderRepository = FolderRepository(database: database)
        templateRepository = TemplateRepository(database: database)
        searchRepository = SearchRepository(database: database)
        recordingRepository = RecordingRepository(database: database)
        transcriptRepository = TranscriptRepository(database: database)
        attendeeRepository = AttendeeRepository(database: database)
        embeddingRepository = EmbeddingRepository(database: database)
        chatRepository = ChatRepository(database: database)
        insightRepository = InsightRepository(database: database)
        outputLogRepository = OutputLogRepository(database: database)
        library = MeetingLibrary(database: database)

        transcriber = WhisperTranscriber(modelsDirectory: root.appendingPathComponent("models", isDirectory: true),
                                         preferredModel: self.settings.settings.transcriptionModel)
        calendarService = CalendarService()
        embedder = NLEmbedder() ?? UnimplementedEmbedder()
        semanticSearchRepository = SemanticSearchRepository(database: database, embedder: embedder)

        if let moved, moved.movedDatabase {
            migrationNotice = "Your meetings were moved to \(root.path) so other tools (like the MCP server) can read them."
        }
        try? templateRepository.seedDefaultsIfEmpty()
        observe()
    }

    /// The pipeline, configured from the current settings and Keychain.
    func makeProcessor(settings: OatSettings, secrets: OatSecrets) -> MeetingProcessor {
        let provider = EnhancementProvider(rawValue: settings.enhancementProvider) ?? .cloud
        return MeetingProcessor(
            database: database, root: root,
            transcriber: transcriber,
            enhancer: NoteEngineFactory.make(provider: provider, secrets: secrets, model: settings.claudeModel),
            embedder: embedder,
            audio: AVAudioPostProcessor(),
            outputs: settings.outputTargets(secrets: secrets),
            sync: settings.syncClient(secrets: secrets, database: database),
            options: MeetingProcessor.Options(settings: settings))
    }

    func makeProcessor() -> MeetingProcessor {
        makeProcessor(settings: settings.settings, secrets: KeychainStore.secrets())
    }

    func noteEngine() -> any NoteEnhancer {
        NoteEngineFactory.make(provider: settings.provider, secrets: KeychainStore.secrets(),
                               model: settings.settings.claudeModel)
    }

    func chatEngine() -> any ChatEngine {
        ChatEngineFactory.make(provider: settings.provider, secrets: KeychainStore.secrets(),
                               model: settings.settings.claudeModel)
    }

    // MARK: - Observation

    private func observe() {
        meetingsObservation = ValueObservation
            .tracking { db in try Meeting.order(Column("startedAt").desc).fetchAll(db) }
            .start(in: database.dbWriter, scheduling: .immediate,
                   onError: { print("Meetings observation error: \($0)") },
                   onChange: { [weak self] in self?.meetings = $0 })
        foldersObservation = ValueObservation
            .tracking { db in try Folder.order(Column("name")).fetchAll(db) }
            .start(in: database.dbWriter, scheduling: .immediate,
                   onError: { print("Folders observation error: \($0)") },
                   onChange: { [weak self] in self?.folders = $0 })
    }

    // MARK: - Folders

    func createFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? folderRepository.create(name: trimmed)
    }

    func deleteFolder(_ folder: Folder) {
        guard let id = folder.id else { return }
        try? folderRepository.delete(id)
    }

    func assignMeeting(_ meeting: Meeting, folderID: Int64?) {
        guard let id = meeting.id else { return }
        try? meetingRepository.setFolder(id, folderId: folderID)
    }

    // MARK: - Search

    /// Keyword (FTS5) results first, then semantic matches not already found.
    func hybridSearch(_ text: String) -> [Meeting] {
        let keyword = (try? searchRepository.search(text)) ?? []
        let semantic = (try? semanticSearchRepository.search(text)) ?? []
        var seen = Set(keyword.compactMap(\.id))
        var result = keyword
        for match in semantic where seen.insert(match.meetingId).inserted {
            if let meeting = meetings.first(where: { $0.id == match.meetingId }) { result.append(meeting) }
        }
        return result
    }

    // MARK: - Meetings

    @discardableResult
    func createMeeting(title: String = "Untitled meeting", calendarEventId: String? = nil) -> Meeting? {
        try? meetingRepository.create(title: title, calendarEventId: calendarEventId)
    }

    func requestNewMeeting() {
        if let meeting = createMeeting() { pendingSelection = meeting.id }
    }

    /// Notes for a calendar event: linked to it, with its attendees and the
    /// default template. Reuses notes already made for it that day.
    @discardableResult
    func createMeeting(from event: EKEvent) -> Int64? {
        let context = CalendarService.context(for: event)
        // A repeating event keeps its identifier, so match on the day too.
        if let existing = meetings.first(where: {
            $0.calendarEventId == context.eventId && Calendar.current.isDate($0.startedAt, inSameDayAs: event.startDate)
        }) { return existing.id }
        guard let meeting = createMeeting(title: context.title, calendarEventId: context.eventId),
              let id = meeting.id else { return nil }
        if let template = settings.settings.defaultTemplateId {
            try? meetingRepository.setTemplate(id, templateId: template)
        }
        let attendees = CalendarService.attendees(from: event).map { Attendee(meetingId: id, name: $0.name, email: $0.email) }
        try? attendeeRepository.replaceAll(for: id, attendees: attendees)
        return id
    }

    /// Attendee names for each meeting, for "Suzanne, Scott & Kent" in lists.
    func attendeeNames(limit: Int = 500) -> [Int64: [String]] {
        let summaries = (try? library.list(MeetingFilter(limit: limit))) ?? []
        return Dictionary(summaries.map { ($0.id, $0.attendees.map(\.name)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Deletes the meeting and its audio.
    /// Points a meeting at a different calendar event (or none): its title
    /// and attendees follow the event.
    func linkEvent(_ meetingId: Int64, to event: CalendarContext?) {
        try? meetingRepository.setCalendarEvent(meetingId, eventId: event?.eventId)
        if let event { try? meetingRepository.updateTitle(meetingId, title: event.title) }
        let attendees = (event?.attendees ?? []).map { Attendee(meetingId: meetingId, name: $0.name, email: $0.email) }
        try? attendeeRepository.replaceAll(for: meetingId, attendees: attendees)
    }

    func deleteMeeting(_ meeting: Meeting) {
        guard let id = meeting.id else { return }
        let directory = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
        try? meetingRepository.delete(id)
        try? FileManager.default.removeItem(at: directory)
    }
}
