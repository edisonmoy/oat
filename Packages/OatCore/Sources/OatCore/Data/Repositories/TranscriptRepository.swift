import Foundation
import GRDB

public struct TranscriptRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func insert(_ segment: TranscriptSegmentRecord) throws -> TranscriptSegmentRecord {
        try database.dbWriter.write { db in
            var seg = segment
            try seg.insert(db)
            return seg
        }
    }

    public func insertAll(_ segments: [TranscriptSegmentRecord]) throws {
        try database.dbWriter.write { db in
            for var seg in segments {
                try seg.insert(db)
            }
        }
    }

    /// Replaces a meeting's whole transcript in one transaction.
    public func replaceAll(meetingId: Int64, segments: [TranscriptSegmentRecord]) throws {
        try database.dbWriter.write { db in
            try TranscriptSegmentRecord.filter(Column("meetingId") == meetingId).deleteAll(db)
            for var seg in segments {
                seg.id = nil
                seg.meetingId = meetingId
                try seg.insert(db)
            }
        }
    }

    public func forMeeting(_ meetingId: Int64) throws -> [TranscriptSegmentRecord] {
        try database.dbWriter.read { db in
            try TranscriptSegmentRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("startTime"), Column("id"))
                .fetchAll(db)
        }
    }

    public func deleteForMeeting(_ meetingId: Int64) throws {
        try database.dbWriter.write { db in
            try TranscriptSegmentRecord
                .filter(Column("meetingId") == meetingId)
                .deleteAll(db)
        }
    }
}
