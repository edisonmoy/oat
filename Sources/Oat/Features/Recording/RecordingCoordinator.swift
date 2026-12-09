import AppKit
import Foundation
import OatCore

/// Owns the meeting lifecycle so it works without any window open:
///
/// * watches mic use and the calendar, and asks (or starts) when a call begins
/// * records mic + system audio, with a rough live transcript
/// * stops when the call ends (if it started it) or when asked
/// * hands the meeting to `MeetingProcessor` in the background
///
/// Recording state lives here, not in a view, so closing the window or
/// switching meetings never stops a recording.
@MainActor
final class RecordingCoordinator: ObservableObject {
    struct ActiveRecording: Equatable {
        var meetingId: Int64
        var recordingId: Int64?
        var startedAt: Date
        var title: String
        var appName: String?
    }

    @Published private(set) var active: ActiveRecording?
    @Published private(set) var liveSegments: [TranscriptSegment] = []
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var systemLevel: Float = 0
    static let systemAudioMissing = """
        Only your microphone is being recorded, so other people won't be in the transcript. \
        Turn on Oat under Screen & System Audio Recording, then quit and reopen Oat.
        """
    @Published private(set) var systemAudioWarning: String?
    @Published private(set) var prompt: DetectedMeeting?
    @Published private(set) var processing: Set<Int64> = []
    @Published var lastError: String?

    private let env: AppEnvironment
    private let recorder = AudioRecorder()
    private var detector: MeetingDetector
    private var detectionTask: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?
    private var feedTask: Task<Void, Never>?
    private var feedContinuation: AsyncStream<(String, [Float])>.Continuation?
    private var liveFeed: LiveTranscriptFeed?
    private var lastMicApps: [AudioClientApp] = []
    private lazy var promptPanel = MeetingPromptPanel(coordinator: self)

    init(env: AppEnvironment) {
        self.env = env
        detector = MeetingDetector(mode: env.settings.settings.detectionMode)
        detector.treatBrowsersAsCalls = env.settings.settings.browsersAsCalls
    }

    var isRecording: Bool { active != nil }

    // MARK: - Detection

    /// Polls mic use every 2 s and the calendar on every tick.
    func startDetection() {
        detectionTask?.cancel()
        detectionTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.detectionTick()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func settingsChanged() {
        detector.mode = env.settings.settings.detectionMode
        detector.treatBrowsersAsCalls = env.settings.settings.browsersAsCalls
        if detector.mode == .off { withdrawPrompt() }
    }

    private func detectionTick() {
        let now = Date()
        let titles = WindowTitles.all()
        let calendar = env.calendarService.currentContext(at: now, windowTitles: titles)
        var actions: [DetectorAction] = []
        let apps = MicActivityMonitor.activeInputApps()
        if apps != lastMicApps {
            lastMicApps = apps
            actions += detector.micClientsChanged(apps, at: now)
        }
        actions += detector.tick(at: now, calendar: calendar, callWindowOpen: CallIdentity.isCallWindow(titles))
        for action in actions { handle(action) }
    }

    func handle(_ action: DetectorAction) {
        switch action {
        case .prompt(let meeting):
            guard !isRecording else { return }
            prompt = meeting
            promptPanel.show()
        case .start(let meeting):
            withdrawPrompt()
            Task { await start(detected: meeting, owner: .detector) }
        case .withdrawPrompt:
            withdrawPrompt()
        case .stop:
            Task { await stop() }
        }
    }

    func acceptPrompt() {
        guard let meeting = prompt else { return }
        withdrawPrompt()
        detector.userAcceptedPrompt()
        Task { await start(detected: meeting, owner: .detector) }
    }

    func dismissPrompt() {
        withdrawPrompt()
        detector.userDismissedPrompt()
    }

    private func withdrawPrompt() {
        prompt = nil
        promptPanel.hide()
    }

    // MARK: - Start / stop

    enum Owner { case user, detector }

    /// Starts recording into `meetingId`, or into a new meeting named after
    /// the calendar event or app.
    @discardableResult
    func start(meetingId: Int64? = nil, detected: DetectedMeeting? = nil, owner: Owner = .user) async -> Int64? {
        guard active == nil else { return active?.meetingId }
        if owner == .user { detector.userStartedRecording() }
        let settings = env.settings.settings
        do {
            let meeting = try prepareMeeting(meetingId: meetingId, detected: detected)
            guard let id = meeting.id else { return nil }

            let folder = Self.partFolder(meetingId: id, at: Date())
            let directory = OatPaths.recordingsDirectory(root: env.root).appendingPathComponent(folder)
            let feed = settings.liveTranscript ? makeLiveFeed() : nil
            let files = try await recorder.start(directory: directory, pinBuiltInMic: settings.pinBuiltInMic,
                                                 onSamples: feed)
            let recording = try env.recordingRepository.create(
                meetingId: id,
                micPath: files.mic.map { "\(folder)/\($0)" },
                systemPath: files.system.map { "\(folder)/\($0)" })
            try env.meetingRepository.setStatus(id, .recording)

            liveSegments = []
            systemAudioWarning = recorder.systemAudioError.map { _ in Self.systemAudioMissing }
            active = ActiveRecording(meetingId: id, recordingId: recording.id, startedAt: recording.startedAt,
                                     title: meeting.title, appName: detected?.app?.name)
            startLevelUpdates()
            env.pendingSelection = id
            return id
        } catch {
            detector.recordingStopped()
            stopLiveFeed()
            lastError = "Couldn't start recording: \(MeetingProcessor.describe(error))"
            return nil
        }
    }

    /// Stops recording and processes the meeting in the background.
    func stop() async {
        guard let current = active else { return }
        active = nil
        levelTask?.cancel()
        micLevel = 0
        systemLevel = 0
        await recorder.stop()
        stopLiveFeed()
        detector.recordingStopped()

        if let recordingId = current.recordingId {
            try? env.recordingRepository.updateDuration(recordingId, duration: Date().timeIntervalSince(current.startedAt))
        }
        try? env.meetingRepository.setEnded(current.meetingId, at: Date())
        process(meetingId: current.meetingId)
    }

    func toggle(meetingId: Int64?) async {
        if isRecording { await stop() } else { await start(meetingId: meetingId) }
    }

    // MARK: - Processing

    /// Transcribes, enhances, indexes and publishes in the background.
    func process(meetingId: Int64) {
        guard !processing.contains(meetingId) else { return }
        processing.insert(meetingId)
        let processor = env.makeProcessor()
        Task.detached(priority: .utility) { [weak self] in
            let report = await processor.process(meetingId: meetingId)
            await MainActor.run {
                self?.processing.remove(meetingId)
                if report.status == .ready { self?.liveSegments = [] }
            }
        }
    }

    /// Picks up meetings a quit or crash left unfinished.
    func resumeInterrupted() {
        let pending = (try? env.meetingRepository.interrupted()) ?? []
        for meeting in pending {
            if let id = meeting.id { process(meetingId: id) }
        }
    }

    // MARK: - Helpers

    private func prepareMeeting(meetingId: Int64?, detected: DetectedMeeting?) throws -> Meeting {
        if let meetingId, let existing = try env.meetingRepository.find(meetingId) { return existing }
        // A detected call already went through matching: no event means an
        // unscheduled call, so don't fall back to whatever is on the calendar.
        let calendar = detected.map(\.calendar)
            ?? env.calendarService.currentContext(windowTitles: WindowTitles.all())
        let title = detected?.suggestedTitle ?? calendar?.title ?? "Untitled meeting"
        let meeting = try env.meetingRepository.create(
            title: title, status: .recording, sourceApp: detected?.app?.name,
            calendarEventId: calendar?.eventId)
        if let id = meeting.id, let template = env.settings.settings.defaultTemplateId {
            try env.meetingRepository.setTemplate(id, templateId: template)
        }
        if let id = meeting.id, let calendar, !calendar.attendees.isEmpty {
            let attendees = calendar.attendees.map { Attendee(meetingId: id, name: $0.name, email: $0.email) }
            try env.attendeeRepository.replaceAll(for: id, attendees: attendees)
        }
        return meeting
    }

    /// Each recording of a meeting gets its own folder, so resuming a meeting
    /// never overwrites earlier audio.
    static func partFolder(meetingId: Int64, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(meetingId)/\(formatter.string(from: date))"
    }

    private func makeLiveFeed() -> LiveSamplesHandler {
        let feed = LiveTranscriptFeed(transcriber: env.transcriber) { [weak self] segments in
            Task { @MainActor in self?.appendLive(segments) }
        }
        liveFeed = feed
        let (stream, continuation) = AsyncStream<(String, [Float])>.makeStream()
        feedContinuation = continuation
        feedTask = Task.detached(priority: .userInitiated) { [transcriber = env.transcriber] in
            try? await transcriber.loadModel()
            for await (speaker, samples) in stream {
                await feed.append(speaker: speaker, samples: samples)
            }
            await feed.flush()
        }
        return { speaker, samples in continuation.yield((speaker, samples)) }
    }

    private func stopLiveFeed() {
        feedContinuation?.finish()
        feedContinuation = nil
        feedTask = nil
        liveFeed = nil
    }

    private func appendLive(_ segments: [TranscriptSegment]) {
        liveSegments = (liveSegments + segments).sorted { $0.start < $1.start }
    }

    private func startLevelUpdates() {
        levelTask?.cancel()
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                micLevel = recorder.micLevel
                systemLevel = recorder.systemLevel
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
