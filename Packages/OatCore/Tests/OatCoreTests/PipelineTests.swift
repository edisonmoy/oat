import Foundation
import GRDB
@testable import OatCore
import XCTest

/// Returns canned segments per channel, keyed by file name ("mic…" / "system…").
struct FakeTranscriber: SpeechTranscriber {
    var mic: [TranscriptSegment]
    var system: [TranscriptSegment]
    var failure: Error?

    func transcribe(fileURL: URL) async throws -> [TranscriptSegment] {
        if let failure { throw failure }
        return fileURL.lastPathComponent.hasPrefix("mic") ? mic : system
    }
}

struct FakeEnhancer: NoteEnhancer {
    var fail = false
    func enhance(rawNotes: String, transcript: String, template: Template?) async throws -> String {
        if fail { throw NoteEngineError.missingAPIKey }
        return "## Summary\n\(template?.name ?? "default"): \(transcript.split(separator: "\n").count) lines\n\n## Action items\n- [ ] Me: send the deck"
    }
}

/// The mic is louder than its echo on the system channel, so echoes of the
/// user's own voice resolve to "me". "Compresses"
/// by copying to .m4a.
struct FakeAudio: AudioPostProcessor {
    func relativeEnergies(fileURL: URL, segments: [TranscriptSegment]) -> [Float]? {
        Array(repeating: fileURL.lastPathComponent.hasPrefix("mic") ? 1.5 : 0.3, count: segments.count)
    }

    func compress(fileURL: URL) async throws -> URL? {
        let out = fileURL.deletingPathExtension().appendingPathExtension("m4a")
        try Data("compressed".utf8).write(to: out)
        return out
    }
}

struct FakeEmbedder: Embedder {
    func embed(_ text: String) -> [Float] { [1, Float(text.count % 7), 0.5] }
}

final class PipelineTests: XCTestCase {
    var root: URL!
    var database: AppDatabase!

    let micLines = [
        TranscriptSegment(speaker: "", start: 1, end: 4, text: "Hi everyone, thanks for joining the review."),
        TranscriptSegment(speaker: "", start: 10, end: 14, text: "We should ship the pricing page next week for sure."),
        TranscriptSegment(speaker: "", start: 20, end: 21, text: "[BLANK_AUDIO]")
    ]
    let systemLines = [
        TranscriptSegment(speaker: "", start: 5, end: 9, text: "Happy to be here, the numbers look great."),
        // Echo of the mic line on the system channel: should be dropped from "them".
        TranscriptSegment(speaker: "", start: 10.5, end: 14, text: "We should ship the pricing page next week for sure.")
    ]

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("oat-pipe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = try AppDatabase.openShared(at: OatPaths.databaseURL(root: root))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A meeting with mic.caf + system.caf on disk, status recording.
    func makeRecordedMeeting(title: String = "Review") throws -> Int64 {
        let meeting = try MeetingRepository(database: database).create(title: title, startedAt: Date(), status: .recording)
        let id = meeting.id!
        let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: dir.appendingPathComponent("mic.caf"))
        try Data(count: 2000).write(to: dir.appendingPathComponent("system.caf"))
        _ = try RecordingRepository(database: database).create(meetingId: id, micPath: "\(id)/mic.caf", systemPath: "\(id)/system.caf")
        try NoteRepository(database: database).saveRawNote(meetingId: id, markdown: "- pricing page")
        return id
    }

    func processor(transcriber: FakeTranscriber? = nil, enhancer: FakeEnhancer? = FakeEnhancer(),
                   outputs: [any OutputTarget] = [], options: MeetingProcessor.Options = .init()) -> MeetingProcessor {
        MeetingProcessor(database: database, root: root,
                         transcriber: transcriber ?? FakeTranscriber(mic: micLines, system: systemLines),
                         enhancer: enhancer, embedder: FakeEmbedder(), audio: FakeAudio(),
                         outputs: outputs, options: options)
    }

    func testHappyPathRunsEveryStep() async throws {
        let id = try makeRecordedMeeting()
        let outDir = root.appendingPathComponent("out")
        let report = await processor(outputs: [MarkdownFolderOutput(directory: outDir)]).process(meetingId: id)

        XCTAssertEqual(report.status, .ready, report.error ?? "")
        let meeting = try MeetingRepository(database: database).find(id)!
        XCTAssertEqual(meeting.meetingStatus, .ready)
        XCTAssertNil(meeting.processingError)
        XCTAssertNotNil(meeting.endedAt)

        // Transcript: blank-audio tag gone, echo removed, interleaved by time.
        let segments = try TranscriptRepository(database: database).forMeeting(id)
        XCTAssertEqual(segments.map(\.speaker), ["me", "them", "me"])
        XCTAssertEqual(report.droppedEchoes, 1)
        XCTAssertFalse(report.notices.isEmpty)
        XCTAssertFalse(segments.contains { $0.text.contains("BLANK") })

        // Enhanced, indexed, analyzed.
        XCTAssertTrue(report.enhanced)
        XCTAssertEqual(try NoteRepository(database: database).enhancedNote(for: id)?.contentMarkdown.contains("3 lines"), true)
        XCTAssertGreaterThan(report.embedded, 0)
        let insight = try InsightRepository(database: database).forMeeting(id)
        XCTAssertEqual(insight?.openActionItems, 1)
        XCTAssertGreaterThan(insight?.talkSecondsMe ?? 0, 0)

        // Audio compressed only after the transcript was saved; originals removed.
        let recording = try RecordingRepository(database: database).forMeeting(id).first!
        XCTAssertTrue(recording.compressed)
        XCTAssertEqual(recording.micPath, "\(id)/mic.m4a")
        XCTAssertEqual(recording.systemPath, "\(id)/system.m4a")
        let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["mic.m4a", "system.m4a"])
        XCTAssertEqual(recording.duration, 14)

        // Pushed to outputs and logged.
        XCTAssertEqual(report.outputs.map(\.status), ["ok"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outDir.path).count, 1)
        XCTAssertEqual(try OutputLogRepository(database: database).forMeeting(id).count, 1)
    }

    func testResumedRecordingAppendsAfterEarlierPart() async throws {
        let id = try makeRecordedMeeting()
        let options: MeetingProcessor.Options = {
            var o = MeetingProcessor.Options()
            o.compressAudio = false
            return o
        }()
        _ = await processor(options: options).process(meetingId: id)
        let first = try TranscriptRepository(database: database).forMeeting(id)
        XCTAssertEqual(first.count, 3)

        // Second part, started 10 minutes after the first.
        let firstStart = try RecordingRepository(database: database).forMeeting(id).first!.startedAt
        let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)/part2")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 10).write(to: dir.appendingPathComponent("mic.caf"))
        _ = try RecordingRepository(database: database).create(
            meetingId: id, micPath: "\(id)/part2/mic.caf", systemPath: nil, startedAt: firstStart.addingTimeInterval(600))
        try MeetingRepository(database: database).setStatus(id, .recording)

        let part = FakeTranscriber(mic: [TranscriptSegment(speaker: "", start: 2, end: 5, text: "Picking up where we left off.")], system: [])
        let report = await processor(transcriber: part, options: options).process(meetingId: id)
        XCTAssertEqual(report.status, .ready, report.error ?? "")
        var segments = try TranscriptRepository(database: database).forMeeting(id)
        XCTAssertEqual(segments.count, 4)
        XCTAssertEqual(Array(segments.prefix(3)).map(\.text), first.map(\.text))
        XCTAssertEqual(segments.last?.startTime, 602)

        // Running the same part again doesn't duplicate it.
        _ = await processor(transcriber: part, options: options).process(meetingId: id)
        segments = try TranscriptRepository(database: database).forMeeting(id)
        XCTAssertEqual(segments.count, 4)
    }

    func testTranscriptionFailureKeepsAudioAndMarksFailed() async throws {
        let id = try makeRecordedMeeting()
        let failing = FakeTranscriber(mic: [], system: [], failure: NSError(domain: "whisper", code: 7, userInfo: [NSLocalizedDescriptionKey: "model crashed"]))
        let report = await processor(transcriber: failing).process(meetingId: id)

        XCTAssertEqual(report.status, .failed)
        let meeting = try MeetingRepository(database: database).find(id)!
        XCTAssertEqual(meeting.meetingStatus, .failed)
        XCTAssertEqual(meeting.processingError, "model crashed")
        let recording = try RecordingRepository(database: database).forMeeting(id).first!
        XCTAssertFalse(recording.compressed)
        let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["mic.caf", "system.caf"])

        // Retrying with a working model recovers.
        let retry = await processor().process(meetingId: id)
        XCTAssertEqual(retry.status, .ready)
        XCTAssertNil(try MeetingRepository(database: database).find(id)?.processingError)
    }

    func testMissingTranscriberFailsWithReadableMessage() async throws {
        let id = try makeRecordedMeeting()
        let p = MeetingProcessor(database: database, root: root, transcriber: nil, enhancer: nil)
        let report = await p.process(meetingId: id)
        XCTAssertEqual(report.status, .failed)
        XCTAssertTrue(report.error?.contains("Settings") ?? false)
    }

    func testEnhancementFailureIsAWarningNotAFailure() async throws {
        let id = try makeRecordedMeeting()
        let report = await processor(enhancer: FakeEnhancer(fail: true)).process(meetingId: id)
        XCTAssertEqual(report.status, .ready)
        XCTAssertFalse(report.enhanced)
        let meeting = try MeetingRepository(database: database).find(id)!
        XCTAssertEqual(meeting.meetingStatus, .ready)
        XCTAssertTrue(meeting.processingError?.contains("weren't enhanced") ?? false)
        XCTAssertNotNil(try InsightRepository(database: database).forMeeting(id))
    }

    func testDiscardAudioDeletesFilesAfterTranscription() async throws {
        let id = try makeRecordedMeeting()
        var options = MeetingProcessor.Options()
        options.keepAudio = false
        _ = await processor(options: options).process(meetingId: id)
        XCTAssertTrue(try RecordingRepository(database: database).forMeeting(id).isEmpty)
        let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [], [])
        XCTAssertEqual(try TranscriptRepository(database: database).forMeeting(id).count, 3)
    }

    func testEmptyTranscriptNeverDeletesAudio() async throws {
        let id = try makeRecordedMeeting()
        var options = MeetingProcessor.Options()
        options.keepAudio = false
        let silent = FakeTranscriber(mic: [], system: [])
        _ = await processor(transcriber: silent, options: options).process(meetingId: id)
        XCTAssertEqual(try RecordingRepository(database: database).forMeeting(id).count, 1)
    }

    func testNotesOnlyMeetingIsEnhanced() async throws {
        let meeting = try MeetingRepository(database: database).create(title: "Call notes", startedAt: Date())
        try NoteRepository(database: database).saveRawNote(meetingId: meeting.id!, markdown: "- follow up with legal")
        let report = await processor().process(meetingId: meeting.id!)
        XCTAssertEqual(report.status, .ready)
        XCTAssertTrue(report.enhanced)
    }

    func testTemplateIsPassedToEnhancer() async throws {
        let id = try makeRecordedMeeting()
        let template = try TemplateRepository(database: database).save(Template(name: "Board", systemPrompt: "x"))
        try MeetingRepository(database: database).setTemplate(id, templateId: template.id)
        _ = await processor().process(meetingId: id)
        XCTAssertTrue(try NoteRepository(database: database).enhancedNote(for: id)?.contentMarkdown.contains("Board:") ?? false)
    }

    func testResumeInterruptedPicksUpRecordingAndProcessing() async throws {
        let a = try makeRecordedMeeting(title: "Crashed while recording")
        let b = try makeRecordedMeeting(title: "Quit while processing")
        try MeetingRepository(database: database).setStatus(b, .processing)
        let done = try MeetingRepository(database: database).create(title: "Done", startedAt: Date())
        let reports = await processor().resumeInterrupted()
        XCTAssertEqual(Set(reports.map(\.meetingId)), [a, b])
        XCTAssertFalse(reports.map(\.meetingId).contains(done.id!))
        XCTAssertTrue(try MeetingRepository(database: database).interrupted().isEmpty)
    }

    func testMissingAudioFilesWarnButFinish() async throws {
        let id = try makeRecordedMeeting()
        try FileManager.default.removeItem(at: OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)"))
        let report = await processor().process(meetingId: id)
        XCTAssertEqual(report.status, .ready)
        XCTAssertTrue(report.warnings.contains { $0.contains("missing") })
    }
}

final class MigrationTests: XCTestCase {
    func testV9FixesBareRecordingPaths() throws {
        let queue = try DatabaseQueue()
        // Migrate to v8, insert an old-style row, then finish.
        try AppDatabase.migrator.migrate(queue, upTo: "v8_parity")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO meeting (id, title, startedAt, uid, status) VALUES (12, 'Old', '2025-01-01 10:00:00.000', 'u12', 'ready')")
            try db.execute(sql: "INSERT INTO recording (meetingId, micPath, systemPath, startedAt) VALUES (12, 'mic.caf', 'system.caf', '2025-01-01 10:00:00.000')")
            try db.execute(sql: "INSERT INTO recording (meetingId, micPath, systemPath, startedAt) VALUES (12, '12/mic.caf', NULL, '2025-01-01 10:00:00.000')")
        }
        let database = try AppDatabase(queue)
        let paths = try database.dbWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT micPath, systemPath FROM recording ORDER BY id").map { [$0["micPath"] as String?, $0["systemPath"] as String?] }
        }
        XCTAssertEqual(paths, [["12/mic.caf", "12/system.caf"], ["12/mic.caf", nil]])
    }

    func testLegacyMigrationCopiesDatabaseAndRecordingsOnce() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("oat-legacy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appendingPathComponent("old")
        let new = base.appendingPathComponent("new")
        let oldDB = try AppDatabase.openShared(at: OatPaths.databaseURL(root: old))
        _ = try MeetingRepository(database: oldDB).create(title: "From 0.1", startedAt: Date())
        let rec = OatPaths.recordingsDirectory(root: old).appendingPathComponent("1")
        try FileManager.default.createDirectory(at: rec, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: rec.appendingPathComponent("mic.caf"))

        let result = try LegacyMigration.run(from: old, to: new)
        XCTAssertEqual(result, LegacyMigration.Result(movedDatabase: true, movedRecordings: 1))
        let newDB = try AppDatabase.openShared(at: OatPaths.databaseURL(root: new))
        XCTAssertEqual(try MeetingRepository(database: newDB).all().map(\.title), ["From 0.1"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: OatPaths.recordingsDirectory(root: new).appendingPathComponent("1/mic.caf").path))
        XCTAssertNil(try LegacyMigration.run(from: old, to: new), "second run is a no-op")
        XCTAssertNil(try LegacyMigration.run(from: base.appendingPathComponent("nothing"), to: base.appendingPathComponent("x")))
    }

    func testLegacySandboxRoot() {
        XCTAssertEqual(OatPaths.legacySandboxRoot(home: URL(fileURLWithPath: "/Users/a")).path,
                       "/Users/a/Library/Containers/com.oat.Oat/Data/Library/Application Support/Oat")
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsAndRoundTrip() throws {
        let s = OatSettings()
        XCTAssertEqual(s.detectionMode, .prompt)
        XCTAssertEqual(s.claudeModel, "claude-opus-5-5")
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(OatSettings.self, from: data), s)
    }

    func testOldOrPartialJSONKeepsDefaults() throws {
        let s = try JSONDecoder().decode(OatSettings.self, from: Data(#"{"keepAudio":false,"detectionMode":"bogus"}"#.utf8))
        XCTAssertFalse(s.keepAudio)
        XCTAssertEqual(s.detectionMode, .prompt)
        XCTAssertTrue(s.compressAudio)
    }

    func testOutputTargetsNeedBothSettingAndSecret() {
        var s = OatSettings()
        XCTAssertTrue(s.outputTargets(secrets: OatSecrets()).isEmpty)
        s.markdownFolder = "  "
        s.slackEnabled = true
        s.notionParent = "abc"
        s.webhookURL = "https://example.com/hook"
        // Slack and Notion need their secrets; blank folder is ignored.
        XCTAssertEqual(s.outputTargets(secrets: OatSecrets()).map(\.id), ["webhook"])
        s.markdownFolder = "~/Notes"
        let all = s.outputTargets(secrets: OatSecrets(slackWebhook: "https://hooks.slack.com/x", notionToken: "secret"))
        XCTAssertEqual(all.map(\.id), ["markdown", "slack", "notion", "webhook"])
        XCTAssertFalse((all[0] as? MarkdownFolderOutput)?.directory.path.contains("~") ?? true)
    }

    func testSyncClientNeedsServerAndToken() throws {
        let db = try AppDatabase.inMemory()
        var s = OatSettings()
        s.cloudServer = "https://oat.example.com"
        XCTAssertNil(s.syncClient(secrets: OatSecrets(), database: db))
        XCTAssertNotNil(s.syncClient(secrets: OatSecrets(cloudToken: "t"), database: db))
    }

    func testProcessorOptionsFollowSettings() {
        var s = OatSettings()
        s.autoEnhance = false
        s.keepAudio = false
        let o = MeetingProcessor.Options(settings: s)
        XCTAssertFalse(o.enhance)
        XCTAssertFalse(o.keepAudio)
        XCTAssertTrue(o.pushOutputs)
    }

    func testSecretsLookup() {
        let secrets = OatSecrets { $0 == .notionToken ? "n" : nil }
        XCTAssertEqual(secrets.notionToken, "n")
        XCTAssertNil(secrets.anthropicKey)
    }
}
