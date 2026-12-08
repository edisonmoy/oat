import XCTest
import GRDB
@testable import OatCore

final class InsightAnalyzerTests: XCTestCase {
    func testTalkTimeWordsAndSentiment() {
        let segs = [
            TranscriptSegmentRecord(meetingId: 1, speaker: "me", startTime: 0, endTime: 10, text: "This is great, I love the progress"),
            TranscriptSegmentRecord(meetingId: 1, speaker: "them", startTime: 10, endTime: 40, text: "Thanks, we are really excited and happy with the results")
        ]
        let insight = InsightAnalyzer.analyze(meetingId: 1, segments: segs, rawNotes: "", enhancedNotes: nil)
        XCTAssertEqual(insight.talkSecondsMe, 10)
        XCTAssertEqual(insight.talkSecondsThem, 30)
        XCTAssertEqual(insight.wordsMe, 7)
        XCTAssertEqual(insight.talkRatioMe ?? 0, 0.25, accuracy: 0.001)
        XCTAssertGreaterThan(insight.sentiment, 0.15)
        XCTAssertEqual(insight.sentimentLabel, "positive")
    }

    func testNegationAndNegativeCalls() {
        XCTAssertLessThan(InsightAnalyzer.sentiment(of: "This is not good. We are frustrated, the launch is delayed and broken, and customers are upset."), -0.15)
        XCTAssertEqual(InsightAnalyzer.sentiment(of: ""), 0)
        XCTAssertEqual(InsightAnalyzer.sentiment(of: "the table is wooden"), 0)
        XCTAssertEqual(InsightAnalyzer.label(for: 0.05), "neutral")
        XCTAssertEqual(InsightAnalyzer.label(for: -0.5), "negative")
    }

    func testOneWordCantSwingSentimentFully() {
        let score = InsightAnalyzer.sentiment(of: "terrible")
        XCTAssertGreaterThan(score, -0.2)
        XCTAssertLessThan(score, 0)
    }

    func testActionItemsFromHeadingsAndCheckboxes() {
        let notes = """
        ## Summary
        - We agreed on pricing
        - Dana: this is a summary bullet, not a task

        ## Action items
        - **Dana**: send the revised deck by Friday
        - Sam — book the follow-up
        1. Update the CRM (@lee)
        - follow up with legal

        Decisions:
        - Ship in March

        - [ ] Draft the press release
        - [x] Confirm venue
        """
        let items = InsightAnalyzer.actionItems(in: notes)
        XCTAssertEqual(items.map(\.text), [
            "send the revised deck by Friday",
            "book the follow-up",
            "Update the CRM (@lee)",
            "follow up with legal",
            "Draft the press release",
            "Confirm venue"
        ])
        XCTAssertEqual(items.map(\.owner), ["Dana", "Sam", "lee", nil, nil, nil])
        XCTAssertEqual(items.map(\.done), [false, false, false, false, false, true])
    }

    func testActionItemsNextStepsBoldHeading() {
        let items = InsightAnalyzer.actionItems(in: "**Next steps**\n- Send contract\nSome closing prose.\n- not an item")
        XCTAssertEqual(items.map(\.text), ["Send contract"])
    }

    func testInsightPrefersEnhancedNotesForActionItems() {
        let insight = InsightAnalyzer.analyze(meetingId: 1, segments: [], rawNotes: "- [ ] raw task", enhancedNotes: "## Next steps\n- enhanced task")
        XCTAssertEqual(insight.actionItems.map(\.text), ["enhanced task"])
        XCTAssertEqual(insight.openActionItems, 1)
        let rawOnly = InsightAnalyzer.analyze(meetingId: 1, segments: [], rawNotes: "- [ ] raw task", enhancedNotes: "")
        XCTAssertEqual(rawOnly.actionItems.map(\.text), ["raw task"])
    }

    func testTopicsPreferRepeatedPhrases() {
        let text = String(repeating: "The pricing page needs work. Enterprise pricing page review. ", count: 3) + "Onboarding flow onboarding flow."
        let topics = InsightAnalyzer.topics(in: text)
        XCTAssertEqual(topics.first, "pricing page")
        XCTAssertTrue(topics.contains("onboarding flow"))
        XCTAssertFalse(topics.contains("pricing"))
    }
}

final class MeetingLibraryTests: XCTestCase {
    var db: AppDatabase!
    var library: MeetingLibrary!
    var ids: [Int64] = []

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
        library = MeetingLibrary(database: db)
        let meetings = MeetingRepository(database: db)
        let attendees = AttendeeRepository(database: db)
        let folders = FolderRepository(database: db)
        let sales = try folders.create(name: "Sales")
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let a = try meetings.create(title: "Acme discovery", startedAt: base, folderId: sales.id)
        let b = try meetings.create(title: "Acme pricing", startedAt: base.addingTimeInterval(86_400))
        let c = try meetings.create(title: "1:1 with Sam", startedAt: base.addingTimeInterval(2 * 86_400))
        ids = [a.id!, b.id!, c.id!]
        try attendees.replaceAll(for: a.id!, attendees: [
            Attendee(meetingId: 0, name: "Dana Lee", email: "dana@acme.com"),
            Attendee(meetingId: 0, name: "Raj", email: "raj@acme.com")
        ])
        try attendees.replaceAll(for: b.id!, attendees: [Attendee(meetingId: 0, name: "Dana L.", email: "DANA@acme.com")])
        try attendees.replaceAll(for: c.id!, attendees: [Attendee(meetingId: 0, name: "Sam", email: "sam@gmail.com")])

        try TranscriptRepository(database: db).insert(TranscriptSegmentRecord(meetingId: b.id!, speaker: "them", startTime: 0, endTime: 1, text: "too expensive"))
        try NoteRepository(database: db).saveEnhancedNote(meetingId: b.id!, markdown: "## Next steps\n- send quote")
        try RecordingRepository(database: db).create(meetingId: c.id!, micPath: "3/mic.caf", systemPath: nil)
        try InsightRepository(database: db).save(InsightAnalyzer.analyze(
            meetingId: b.id!, segments: [], rawNotes: "", enhancedNotes: "frustrated and upset, this is bad\n## Next steps\n- send quote"))
    }

    func testListNewestFirstWithFlags() throws {
        let all = try library.list()
        XCTAssertEqual(all.map(\.id), ids.reversed())
        let pricing = all[1]
        XCTAssertTrue(pricing.hasTranscript)
        XCTAssertTrue(pricing.hasEnhancedNotes)
        XCTAssertFalse(pricing.hasRecording)
        XCTAssertEqual(pricing.openActionItems, 1)
        XCTAssertTrue(all[0].hasRecording)
        XCTAssertEqual(all[2].folder, "Sales")
        XCTAssertEqual(all[2].attendees.map(\.name), ["Dana Lee", "Raj"])
    }

    func testFilters() throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(try library.list(MeetingFilter(from: base.addingTimeInterval(3600))).count, 2)
        XCTAssertEqual(try library.list(MeetingFilter(to: base.addingTimeInterval(3600))).map(\.id), [ids[0]])
        XCTAssertEqual(try library.list(MeetingFilter(attendee: "dana")).count, 2)
        XCTAssertEqual(try library.list(MeetingFilter(attendee: "RAJ@ACME")).map(\.id), [ids[0]])
        XCTAssertEqual(try library.list(MeetingFilter(companyDomain: "acme.com")).count, 2)
        XCTAssertEqual(try library.list(MeetingFilter(folderId: try FolderRepository(database: db).named("sales")!.id)).count, 1)
        XCTAssertEqual(try library.list(MeetingFilter(sentimentBelow: -0.1)).map(\.id), [ids[1]])
        XCTAssertEqual(try library.list(MeetingFilter(hasOpenActionItems: true)).map(\.id), [ids[1]])
        XCTAssertEqual(try library.list(MeetingFilter(hasOpenActionItems: false)).count, 2)
        XCTAssertEqual(try library.list(MeetingFilter(limit: 1, offset: 1)).map(\.id), [ids[1]])
        XCTAssertEqual(try library.list(MeetingFilter(status: .failed)).count, 0)
    }

    func testDetail() throws {
        let detail = try XCTUnwrap(try library.detail(ids[1]))
        XCTAssertEqual(detail.summary.title, "Acme pricing")
        XCTAssertEqual(detail.enhancedNotes, "## Next steps\n- send quote")
        XCTAssertEqual(detail.rawNotes, "")
        XCTAssertEqual(detail.insight?.actionItems.map(\.text), ["send quote"])
        XCTAssertNil(try library.detail(9999))
    }

    func testPeopleAndCompanies() throws {
        let people = try library.people()
        let dana = try XCTUnwrap(people.first)
        XCTAssertEqual(dana.email, "dana@acme.com")
        XCTAssertEqual(dana.meetingCount, 2)
        XCTAssertEqual(dana.name, "Dana L.")  // most recent spelling wins
        XCTAssertEqual(dana.company, "acme.com")
        XCTAssertEqual(people.first { $0.name == "Sam" }?.company, nil)
        XCTAssertEqual(try library.people(matching: "raj").map(\.name), ["Raj"])

        let companies = try library.companies()
        XCTAssertEqual(companies.map(\.domain), ["acme.com"])
        XCTAssertEqual(companies.first?.meetingCount, 2)
        XCTAssertEqual(companies.first?.people, ["Dana L.", "Raj"])
    }

    func testCompanyDomain() {
        XCTAssertEqual(MeetingLibrary.companyDomain(ofEmail: "A@Acme.COM"), "acme.com")
        XCTAssertNil(MeetingLibrary.companyDomain(ofEmail: "me@gmail.com"))
        XCTAssertNil(MeetingLibrary.companyDomain(ofEmail: "nobody"))
        XCTAssertNil(MeetingLibrary.companyDomain(ofEmail: nil))
    }

    func testKeywordHitsWithSnippets() throws {
        let hits = try SearchRepository(database: db).hits("expensive")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.source, .transcript)
        XCTAssertEqual(hits.first?.snippet, "too **expensive**")
        XCTAssertEqual(hits.first?.speaker, "them")
        XCTAssertTrue(try SearchRepository(database: db).hits("  ").isEmpty)
    }
}

final class SchemaTests: XCTestCase {
    /// A database created by the previous release (v7) must upgrade in place
    /// without losing meetings, and get uids and updatedAt backfilled.
    func testUpgradeFromV7KeepsData() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v7_chat")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO template (name, systemPrompt) VALUES ('1:1', 'x'), ('Mine', 'y')")
            try db.execute(sql: "INSERT INTO meeting (title, startedAt) VALUES ('Old call', '2026-01-02 10:00:00.000')")
            try db.execute(sql: "INSERT INTO note (meetingId, kind, contentMarkdown, updatedAt) VALUES (1, 'raw', 'hello', '2026-01-02 10:00:00.000')")
        }
        let db = try AppDatabase(queue)
        let meeting = try XCTUnwrap(try MeetingRepository(database: db).find(1))
        XCTAssertEqual(meeting.title, "Old call")
        XCTAssertNotNil(meeting.uid)
        XCTAssertEqual(meeting.uid?.count, 32)
        XCTAssertEqual(meeting.updatedAt, meeting.startedAt)
        XCTAssertEqual(meeting.meetingStatus, .ready)
        let templates = try TemplateRepository(database: db).all()
        XCTAssertEqual(templates.first { $0.name == "1:1" }?.isBuiltIn, true)
        XCTAssertEqual(templates.first { $0.name == "Mine" }?.isBuiltIn, false)

        // Seeding afterwards adds only the missing built-ins.
        try TemplateRepository(database: db).seedDefaultsIfEmpty()
        XCTAssertEqual(try TemplateRepository(database: db).all().filter { $0.name == "1:1" }.count, 1)
    }

    func testChildChangesTouchMeetingUpdatedAt() throws {
        let db = try AppDatabase.inMemory()
        let meetings = MeetingRepository(database: db)
        let m = try meetings.create(title: "T", startedAt: Date(timeIntervalSince1970: 0))
        try db.dbWriter.write { try $0.execute(sql: "UPDATE meeting SET updatedAt = '2000-01-01 00:00:00.000', syncedAt = '2000-01-01 00:00:00.000'") }
        XCTAssertTrue(try meetings.needingSync().isEmpty)

        try NoteRepository(database: db).saveRawNote(meetingId: m.id!, markdown: "x")
        XCTAssertEqual(try meetings.needingSync().map(\.id), [m.id])

        try meetings.markSynced(m.id!, at: Date().addingTimeInterval(60))
        XCTAssertTrue(try meetings.needingSync().isEmpty)
        try meetings.updateTitle(m.id!, title: "New")
        // Title change bumps updatedAt (to now, which is before the synced time we set above).
        let after = try XCTUnwrap(try meetings.find(m.id!))
        XCTAssertGreaterThan(after.updatedAt!, Date().addingTimeInterval(-60))
    }

    func testNoOpNoteSaveDoesNotTouch() throws {
        let db = try AppDatabase.inMemory()
        let m = try MeetingRepository(database: db).create()
        let notes = NoteRepository(database: db)
        try notes.save(meetingId: m.id!, kind: .raw, markdown: "a")
        let first = try XCTUnwrap(try notes.note(for: m.id!, kind: .raw))
        Thread.sleep(forTimeInterval: 0.01)
        try notes.save(meetingId: m.id!, kind: .raw, markdown: "a")
        let second = try XCTUnwrap(try notes.note(for: m.id!, kind: .raw))
        XCTAssertEqual(first.updatedAt, second.updatedAt)
        try notes.save(meetingId: m.id!, kind: .raw, markdown: "b")
        XCTAssertGreaterThan(try XCTUnwrap(try notes.note(for: m.id!, kind: .raw)).updatedAt, first.updatedAt)
    }

    func testStatusAndInterrupted() throws {
        let db = try AppDatabase.inMemory()
        let repo = MeetingRepository(database: db)
        let a = try repo.create(status: .recording)
        _ = try repo.create()
        XCTAssertEqual(try repo.interrupted().map(\.id), [a.id])
        try repo.setStatus(a.id!, .failed, error: "boom")
        XCTAssertEqual(try repo.find(a.id!)?.processingError, "boom")
        XCTAssertTrue(try repo.interrupted().isEmpty)
        // Failed meetings are not synced.
        XCTAssertEqual(try repo.needingSync().count, 1)
    }

    func testReadOnlyOpen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("oat.sqlite")
        XCTAssertThrowsError(try AppDatabase.openReadOnly(at: url)) { error in
            XCTAssertEqual(error as? OatError, .databaseNotFound(url.path))
        }
        let writable = try AppDatabase.openShared(at: url)
        try MeetingRepository(database: writable).create(title: "Shared")

        let reader = try AppDatabase.openReadOnly(at: url)
        XCTAssertEqual(try MeetingRepository(database: reader).all().map(\.title), ["Shared"])
        XCTAssertThrowsError(try MeetingRepository(database: reader).create())

        // A schema from a newer Oat is refused rather than misread.
        try writable.dbWriter.write { db in
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99_future')")
        }
        XCTAssertThrowsError(try AppDatabase.openReadOnly(at: url)) { error in
            XCTAssertEqual(error as? OatError, .schemaTooNew)
        }
        try? FileManager.default.removeItem(at: dir)
    }

    func testPaths() {
        let root = OatPaths.root(environment: ["OAT_HOME": "/tmp/oat-test"])
        XCTAssertEqual(root.path, "/tmp/oat-test")
        XCTAssertEqual(OatPaths.databaseURL(root: root).path, "/tmp/oat-test/oat.sqlite")
        XCTAssertEqual(OatPaths.resolveRecordingPath("4/mic.caf", root: root).path, "/tmp/oat-test/recordings/4/mic.caf")
        XCTAssertEqual(OatPaths.resolveRecordingPath("/abs/mic.caf", root: root).path, "/abs/mic.caf")
        #if !os(macOS)
        XCTAssertEqual(OatPaths.root(environment: ["XDG_DATA_HOME": "/x"]).path, "/x/oat")
        #endif
    }

    func testRecordingCompression() throws {
        let db = try AppDatabase.inMemory()
        let m = try MeetingRepository(database: db).create()
        let repo = RecordingRepository(database: db)
        let rec = try repo.create(meetingId: m.id!, micPath: "1/mic.caf", systemPath: "1/system.caf")
        try repo.updateSize(rec.id!, sizeBytes: 1000)
        XCTAssertEqual(try repo.totalSize(), 1000)
        try repo.markCompressed(rec.id!, micPath: "1/mic.m4a", systemPath: "1/system.m4a", sizeBytes: 400)
        let updated = try XCTUnwrap(try repo.forMeeting(m.id!).first)
        XCTAssertTrue(updated.compressed)
        XCTAssertEqual(updated.micPath, "1/mic.m4a")
        XCTAssertEqual(try repo.totalSize(), 400)
    }
}
