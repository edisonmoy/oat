import Foundation
import GRDB

/// A keyword hit inside one meeting.
public struct KeywordHit: Hashable, Sendable {
    public enum Source: String, Sendable { case title, note, transcript }
    public let meetingId: Int64
    public let source: Source
    /// Matching text with the hit wrapped in `**…**`.
    public let snippet: String
    /// Seconds into the meeting, for transcript hits.
    public let time: TimeInterval?
    public let speaker: String?
    /// FTS5 bm25 rank: lower is better.
    public let rank: Double
}

/// Full-text search across meeting titles, note bodies and transcripts.
public struct SearchRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    /// Meetings matching every token in `query`, newest first.
    public func search(_ query: String) throws -> [Meeting] {
        let ids = Set(try hits(query, limit: 500).map(\.meetingId))
        guard !ids.isEmpty else { return [] }
        return try database.dbWriter.read { db in
            try Meeting
                .filter(ids.contains(Column("id")))
                .order(Column("startedAt").desc)
                .fetchAll(db)
        }
    }

    /// Individual hits with snippets, best first.
    public func hits(_ query: String, limit: Int = 50) throws -> [KeywordHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let pattern = FTS5Pattern(matchingAllTokensIn: trimmed) else {
            return []
        }

        return try database.dbWriter.read { db in
            var hits: [KeywordHit] = []
            for row in try Row.fetchAll(db, sql: """
                SELECT m.id AS meetingId, snippet(meeting_ft, 0, '**', '**', '…', 12) AS snip, bm25(meeting_ft) AS rank
                FROM meeting_ft JOIN meeting m ON m.id = meeting_ft.rowid
                WHERE meeting_ft MATCH ? ORDER BY rank LIMIT ?
                """, arguments: [pattern, limit]) {
                hits.append(KeywordHit(meetingId: row["meetingId"], source: .title, snippet: row["snip"],
                                       time: nil, speaker: nil, rank: row["rank"]))
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT n.meetingId AS meetingId, snippet(note_ft, 0, '**', '**', '…', 24) AS snip, bm25(note_ft) AS rank
                FROM note_ft JOIN note n ON n.id = note_ft.rowid
                WHERE note_ft MATCH ? ORDER BY rank LIMIT ?
                """, arguments: [pattern, limit]) {
                hits.append(KeywordHit(meetingId: row["meetingId"], source: .note, snippet: row["snip"],
                                       time: nil, speaker: nil, rank: row["rank"]))
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT ts.meetingId AS meetingId, ts.startTime AS t, ts.speaker AS speaker,
                       snippet(transcriptSegment_ft, 0, '**', '**', '…', 24) AS snip, bm25(transcriptSegment_ft) AS rank
                FROM transcriptSegment_ft JOIN transcriptSegment ts ON ts.id = transcriptSegment_ft.rowid
                WHERE transcriptSegment_ft MATCH ? ORDER BY rank LIMIT ?
                """, arguments: [pattern, limit]) {
                hits.append(KeywordHit(meetingId: row["meetingId"], source: .transcript, snippet: row["snip"],
                                       time: row["t"], speaker: row["speaker"], rank: row["rank"]))
            }
            return Array(hits.sorted { $0.rank < $1.rank }.prefix(limit))
        }
    }
}
