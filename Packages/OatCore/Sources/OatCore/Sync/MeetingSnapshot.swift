import Foundation
import GRDB

/// A whole meeting as one JSON document: what integrations receive, what sync
/// uploads, and what the cloud service stores. Audio is never included.
public struct MeetingSnapshot: Codable, Sendable, Equatable {
    public struct Line: Codable, Sendable, Equatable {
        public var speaker: String
        public var start: TimeInterval
        public var end: TimeInterval
        public var text: String
    }

    public var uid: String
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var updatedAt: Date?
    public var folder: String?
    public var template: String?
    public var sourceApp: String?
    public var calendarEventId: String?
    public var attendees: [PersonRef]
    public var rawNotes: String
    public var enhancedNotes: String?
    public var transcript: [Line]
    public var insight: InsightSummary?

    /// Markdown rendering of the meeting (notes + transcript).
    public var markdown: String {
        MeetingMarkdown.render(
            meeting: Meeting(title: title, startedAt: startedAt, endedAt: endedAt),
            attendees: attendees.map { Attendee(meetingId: 0, name: $0.name, email: $0.email) },
            rawNotes: rawNotes,
            enhancedNotes: enhancedNotes,
            segments: transcriptRecords(meetingId: 0)
        )
    }

    func transcriptRecords(meetingId: Int64) -> [TranscriptSegmentRecord] {
        transcript.map {
            TranscriptSegmentRecord(meetingId: meetingId, speaker: $0.speaker, startTime: $0.start,
                                    endTime: $0.end, text: $0.text)
        }
    }

    // MARK: - Load

    public static func load(meetingId: Int64, from database: AppDatabase) throws -> MeetingSnapshot {
        try database.dbWriter.read { db in
            guard let meeting = try Meeting.fetchOne(db, key: meetingId) else {
                throw OatError.notFound("meeting \(meetingId)")
            }
            let attendees = try Attendee.filter(Column("meetingId") == meetingId).order(Column("name")).fetchAll(db)
            let notes = try Note.filter(Column("meetingId") == meetingId).fetchAll(db)
            let segments = try TranscriptSegmentRecord.filter(Column("meetingId") == meetingId)
                .order(Column("startTime"), Column("id")).fetchAll(db)
            let folder = try meeting.folderId.flatMap { try Folder.fetchOne(db, key: $0)?.name }
            let template = try meeting.templateId.flatMap { try Template.fetchOne(db, key: $0)?.name }
            let insight = try MeetingInsight.fetchOne(db, key: meetingId).map(InsightSummary.init)
            return MeetingSnapshot(
                uid: meeting.uid ?? "local-\(meetingId)",
                title: meeting.title,
                startedAt: meeting.startedAt,
                endedAt: meeting.endedAt,
                updatedAt: meeting.updatedAt,
                folder: folder,
                template: template,
                sourceApp: meeting.sourceApp,
                calendarEventId: meeting.calendarEventId,
                attendees: attendees.map { PersonRef(name: $0.name, email: $0.email) },
                rawNotes: notes.first { $0.kind == Note.Kind.raw.rawValue }?.contentMarkdown ?? "",
                enhancedNotes: notes.first { $0.kind == Note.Kind.enhanced.rawValue }?.contentMarkdown,
                transcript: segments.map { Line(speaker: $0.speaker, start: $0.startTime, end: $0.endTime, text: $0.text) },
                insight: insight
            )
        }
    }

    // MARK: - Store

    /// Inserts or replaces the meeting with this snapshot's `uid`. Used by the
    /// cloud service and by import. Returns the local meeting id.
    @discardableResult
    // swiftlint:disable:next function_body_length
    public func upsert(into database: AppDatabase) throws -> Int64 {
        try database.dbWriter.write { db in
            var meeting = try Meeting.filter(Column("uid") == uid).fetchOne(db)
                ?? Meeting(title: title, startedAt: startedAt, uid: uid)
            meeting.title = title
            meeting.startedAt = startedAt
            meeting.endedAt = endedAt
            meeting.sourceApp = sourceApp
            meeting.calendarEventId = calendarEventId
            meeting.status = MeetingStatus.ready.rawValue
            if let folder {
                if let existing = try Folder.filter(sql: "lower(name) = lower(?)", arguments: [folder]).fetchOne(db) {
                    meeting.folderId = existing.id
                } else {
                    var created = Folder(name: folder)
                    try created.insert(db)
                    meeting.folderId = created.id
                }
            } else {
                meeting.folderId = nil
            }
            try meeting.save(db)
            guard let id = meeting.id else { throw OatError.notFound("meeting id") }

            try Attendee.filter(Column("meetingId") == id).deleteAll(db)
            for person in attendees {
                var att = Attendee(meetingId: id, name: person.name, email: person.email)
                try att.insert(db)
            }

            try Note.filter(Column("meetingId") == id).deleteAll(db)
            var raw = Note(meetingId: id, kind: Note.Kind.raw.rawValue, contentMarkdown: rawNotes, updatedAt: updatedAt ?? Date())
            try raw.insert(db)
            if let enhancedNotes {
                var enhanced = Note(meetingId: id, kind: Note.Kind.enhanced.rawValue,
                                    contentMarkdown: enhancedNotes, updatedAt: updatedAt ?? Date())
                try enhanced.insert(db)
            }

            try TranscriptSegmentRecord.filter(Column("meetingId") == id).deleteAll(db)
            for var seg in transcriptRecords(meetingId: id) {
                try seg.insert(db)
            }

            if let insight {
                let record = MeetingInsight(
                    meetingId: id,
                    talkSecondsMe: insight.talkTimeMeSeconds,
                    talkSecondsThem: insight.talkTimeThemSeconds,
                    wordsMe: 0, wordsThem: 0,
                    sentiment: insight.sentiment,
                    sentimentLabel: insight.sentimentLabel,
                    actionItems: insight.actionItems,
                    topics: insight.topics
                )
                try record.save(db)
            } else {
                try MeetingInsight.deleteOne(db, key: id)
            }
            return id
        }
    }

    /// Encoder/decoder with ISO-8601 dates, used on the wire everywhere.
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
