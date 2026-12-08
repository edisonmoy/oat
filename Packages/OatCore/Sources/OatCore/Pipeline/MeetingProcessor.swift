import Foundation

/// Speech-to-text for one recorded channel. The app uses WhisperKit.
public protocol SpeechTranscriber: Sendable {
    /// Transcribes an audio file. The returned segments' `speaker` is ignored.
    func transcribe(fileURL: URL) async throws -> [TranscriptSegment]
}

/// Turns rough notes plus a transcript into finished notes (Claude or on-device).
public protocol NoteEnhancer: Sendable {
    func enhance(rawNotes: String, transcript: String, template: Template?) async throws -> String
}

/// Audio work that needs platform codecs (AVFoundation on macOS).
public protocol AudioPostProcessor: Sendable {
    /// Loudness of each segment relative to the file's median, or nil if unknown.
    func relativeEnergies(fileURL: URL, segments: [TranscriptSegment]) -> [Float]?
    /// Re-encodes a file losslessly and returns the new file; the caller
    /// deletes the original. nil means "leave it as is".
    func compress(fileURL: URL) async throws -> URL?
}

/// Everything that happens after a meeting ends, in order:
///
/// 1. transcribe each channel, drop non-speech, remove echoes and fix drift
/// 2. enhance the notes with the meeting's template
/// 3. index notes and transcript for semantic search
/// 4. compute insights (talk time, sentiment, action items)
/// 5. compress (or delete) the audio, only once the transcript is saved
/// 6. push to the user's outputs and sync to the cloud
///
/// Status moves recording → processing → ready, or failed with a reason. Raw
/// audio is never deleted unless transcription succeeded.
public struct MeetingProcessor: Sendable {
    public struct Options: Sendable {
        public var enhance = true
        public var keepAudio = true
        public var compressAudio = true
        public var pushOutputs = true
        public init() {}
    }

    public struct Report: Sendable {
        public var meetingId: Int64
        public var status: MeetingStatus
        public var segments = 0
        public var droppedEchoes = 0
        public var enhanced = false
        public var embedded = 0
        public var compressedBytes: Int64?
        public var outputs: [OutputLog] = []
        public var synced = false
        /// Non-fatal problems (enhancement failed, an output failed, ...),
        /// saved on the meeting so the user sees them.
        public var warnings: [String] = []
        /// Informational notes about the transcript (echoes removed, drift fixed).
        public var notices: [String] = []
        public var error: String?
    }

    public let database: AppDatabase
    public let root: URL
    public let transcriber: (any SpeechTranscriber)?
    public let enhancer: (any NoteEnhancer)?
    public let embedder: any Embedder
    public let audio: (any AudioPostProcessor)?
    public let outputs: [any OutputTarget]
    public let sync: SyncClient?
    public let options: Options

    public init(
        database: AppDatabase, root: URL,
        transcriber: (any SpeechTranscriber)?, enhancer: (any NoteEnhancer)?,
        embedder: any Embedder = UnimplementedEmbedder(), audio: (any AudioPostProcessor)? = nil,
        outputs: [any OutputTarget] = [], sync: SyncClient? = nil, options: Options = Options()
    ) {
        self.database = database
        self.root = root
        self.transcriber = transcriber
        self.enhancer = enhancer
        self.embedder = embedder
        self.audio = audio
        self.outputs = outputs
        self.sync = sync
        self.options = options
    }

    // MARK: - Run

    public func process(meetingId: Int64) async -> Report {
        var report = Report(meetingId: meetingId, status: .processing)
        let meetings = MeetingRepository(database: database)
        do {
            guard let meeting = try meetings.find(meetingId) else { throw OatError.notFound("meeting \(meetingId)") }
            if meeting.endedAt == nil { try meetings.setEnded(meetingId, at: Date()) }
            try meetings.setStatus(meetingId, .processing)

            let recording = try RecordingRepository(database: database).forMeeting(meetingId).first
            if let recording, !recording.compressed {
                try await transcribe(recording, meetingId: meetingId, report: &report)
            } else {
                report.segments = try TranscriptRepository(database: database).forMeeting(meetingId).count
            }
        } catch {
            let message = Self.describe(error)
            try? meetings.setStatus(meetingId, .failed, error: message)
            report.status = .failed
            report.error = message
            return report
        }

        await enhance(meetingId: meetingId, report: &report)
        index(meetingId: meetingId, report: &report)
        analyze(meetingId: meetingId, report: &report)
        await tidyAudio(meetingId: meetingId, report: &report)

        let warning = report.warnings.isEmpty ? nil : report.warnings.joined(separator: "\n")
        try? meetings.setStatus(meetingId, .ready, error: warning)
        report.status = .ready

        await publish(meetingId: meetingId, report: &report)
        return report
    }

    /// Picks up meetings a crash or quit left half done.
    public func resumeInterrupted() async -> [Report] {
        let pending = (try? MeetingRepository(database: database).interrupted()) ?? []
        var reports: [Report] = []
        for meeting in pending {
            guard let id = meeting.id else { continue }
            reports.append(await process(meetingId: id))
        }
        return reports
    }

    // MARK: - Steps

    func transcribe(_ recording: Recording, meetingId: Int64, report: inout Report) async throws {
        let channels: [(String, String?)] = [(Speaker.me, recording.micPath), (Speaker.them, recording.systemPath)]
        let files = channels.compactMap { speaker, stored -> (String, URL)? in
            guard let stored else { return nil }
            let url = OatPaths.resolveRecordingPath(stored, root: root)
            return FileManager.default.fileExists(atPath: url.path) ? (speaker, url) : nil
        }
        guard !files.isEmpty else {
            report.warnings.append("The recording's audio files are missing.")
            return
        }
        guard let transcriber else { throw TranscriptionUnavailable() }

        var mic: [TranscriptSegment] = []
        var system: [TranscriptSegment] = []
        for (speaker, url) in files {
            var segments = try await transcriber.transcribe(fileURL: url).map {
                TranscriptSegment(speaker: speaker, start: $0.start, end: $0.end, text: $0.text)
            }
            if let energies = audio?.relativeEnergies(fileURL: url, segments: segments), energies.count == segments.count {
                for i in segments.indices { segments[i].relativeEnergy = energies[i] }
            }
            segments = HallucinationFilter.clean(segments)
            if speaker == Speaker.me { mic = segments } else { system = segments }
        }

        let merged = TranscriptMerger().merge(mic: mic, system: system)
        report.droppedEchoes = merged.droppedEchoes
        report.notices.append(contentsOf: merged.warnings)

        // A meeting recorded in several parts (stopped, then resumed): this
        // part's times continue from when it started, after the first part.
        // Earlier parts' segments are kept, so re-running a part is harmless.
        let parts = try RecordingRepository(database: database).forMeeting(meetingId)
        let firstStart = parts.map(\.startedAt).min() ?? recording.startedAt
        let offset = max(0, recording.startedAt.timeIntervalSince(firstStart))
        let transcripts = TranscriptRepository(database: database)
        let earlier = offset > 0 ? try transcripts.forMeeting(meetingId).filter { $0.startTime < offset } : []
        let records = earlier.map {
            TranscriptSegmentRecord(meetingId: meetingId, speaker: $0.speaker, startTime: $0.startTime,
                                    endTime: $0.endTime, text: $0.text)
        } + merged.segments.map {
            TranscriptSegmentRecord(meetingId: meetingId, speaker: $0.speaker, startTime: $0.start + offset,
                                    endTime: $0.end + offset, text: $0.text)
        }
        try transcripts.replaceAll(meetingId: meetingId, segments: records)
        report.segments = records.count
        if recording.duration == nil, let id = recording.id, let end = merged.segments.map(\.end).max() {
            try RecordingRepository(database: database).updateDuration(id, duration: end)
        }
    }

    func enhance(meetingId: Int64, report: inout Report) async {
        guard options.enhance, let enhancer else { return }
        do {
            let notes = NoteRepository(database: database)
            let raw = try notes.note(for: meetingId, kind: .raw)?.contentMarkdown ?? ""
            let segments = try TranscriptRepository(database: database).forMeeting(meetingId)
            guard !segments.isEmpty || !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let meeting = try MeetingRepository(database: database).find(meetingId)
            let template = try meeting?.templateId.flatMap { try TemplateRepository(database: database).find($0) }
            let enhanced = try await enhancer.enhance(
                rawNotes: raw, transcript: TranscriptFormatter.text(segments), template: template
            )
            guard !enhanced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            try notes.saveEnhancedNote(meetingId: meetingId, markdown: enhanced)
            report.enhanced = true
        } catch {
            report.warnings.append("Notes weren't enhanced: \(Self.describe(error))")
        }
    }

    func index(meetingId: Int64, report: inout Report) {
        guard !embedder.embed("probe").isEmpty else { return }
        let service = EmbeddingService(embedder: embedder, repository: EmbeddingRepository(database: database))
        do {
            let notes = NoteRepository(database: database)
            for kind in [Note.Kind.raw, .enhanced] {
                if let note = try notes.note(for: meetingId, kind: kind) { try service.indexNote(note) }
            }
            let segments = try TranscriptRepository(database: database).forMeeting(meetingId)
            try service.indexTranscriptSegments(segments, meetingId: meetingId)
            report.embedded = try EmbeddingRepository(database: database).allForMeeting(meetingId).count
        } catch {
            report.warnings.append("Search index wasn't updated: \(Self.describe(error))")
        }
    }

    func analyze(meetingId: Int64, report: inout Report) {
        do {
            let notes = NoteRepository(database: database)
            let insight = InsightAnalyzer.analyze(
                meetingId: meetingId,
                segments: try TranscriptRepository(database: database).forMeeting(meetingId),
                rawNotes: try notes.note(for: meetingId, kind: .raw)?.contentMarkdown ?? "",
                enhancedNotes: try notes.enhancedNote(for: meetingId)?.contentMarkdown
            )
            try InsightRepository(database: database).save(insight)
        } catch {
            report.warnings.append("Insights weren't computed: \(Self.describe(error))")
        }
    }

    /// Runs only after the transcript is safely stored.
    func tidyAudio(meetingId: Int64, report: inout Report) async {
        let recordings = RecordingRepository(database: database)
        guard report.segments > 0, let list = try? recordings.forMeeting(meetingId) else { return }
        for recording in list where !recording.compressed {
            guard let id = recording.id else { continue }
            let stored = [recording.micPath, recording.systemPath]
            let urls = stored.map { $0.map { OatPaths.resolveRecordingPath($0, root: root) } }
            if !options.keepAudio {
                for url in urls.compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
                try? recordings.delete(id)
                continue
            }
            guard options.compressAudio, let audio else { continue }
            do {
                var newPaths: [String?] = []
                var total: Int64 = 0
                for (path, url) in zip(stored, urls) {
                    guard let path, let url, FileManager.default.fileExists(atPath: url.path) else {
                        newPaths.append(path)
                        continue
                    }
                    if let compressed = try await audio.compress(fileURL: url) {
                        try? FileManager.default.removeItem(at: url)
                        newPaths.append((path as NSString).deletingLastPathComponent + "/" + compressed.lastPathComponent)
                        total += Self.size(of: compressed)
                    } else {
                        newPaths.append(path)
                        total += Self.size(of: url)
                    }
                }
                try recordings.markCompressed(id, micPath: newPaths[0], systemPath: newPaths[1], sizeBytes: total)
                report.compressedBytes = total
            } catch {
                report.warnings.append("Audio wasn't compressed: \(Self.describe(error))")
            }
        }
    }

    func publish(meetingId: Int64, report: inout Report) async {
        if options.pushOutputs, !outputs.isEmpty, let snapshot = try? MeetingSnapshot.load(meetingId: meetingId, from: database) {
            report.outputs = await OutputDispatcher(targets: outputs, log: OutputLogRepository(database: database))
                .push(meetingId: meetingId, snapshot: snapshot)
        }
        if let sync {
            do {
                try await sync.upload(meetingId: meetingId)
                if let meeting = try MeetingRepository(database: database).find(meetingId) {
                    try MeetingRepository(database: database).markSynced(meetingId, at: meeting.updatedAt ?? Date())
                }
                report.synced = true
            } catch {
                report.warnings.append("Cloud sync failed: \(Self.describe(error))")
            }
        }
    }

    // MARK: - Helpers

    struct TranscriptionUnavailable: LocalizedError {
        var errorDescription: String? { "No transcription model is available. Open Settings to download one." }
    }

    public static func describe(_ error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription { return localized }
        let ns = error as NSError
        if let message = ns.userInfo[NSLocalizedDescriptionKey] as? String { return message }
        return "\(error)"
    }

    static func size(of url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
