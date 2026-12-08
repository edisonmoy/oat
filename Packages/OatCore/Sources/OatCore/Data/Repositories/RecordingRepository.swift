import Foundation
import GRDB

public struct RecordingRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func create(meetingId: Int64, micPath: String?, systemPath: String?, startedAt: Date = Date()) throws -> Recording {
        try database.dbWriter.write { db in
            var rec = Recording(meetingId: meetingId, micPath: micPath, systemPath: systemPath, startedAt: startedAt)
            try rec.insert(db)
            return rec
        }
    }

    /// Newest first.
    public func forMeeting(_ meetingId: Int64) throws -> [Recording] {
        try database.dbWriter.read { db in
            try Recording
                .filter(Column("meetingId") == meetingId)
                .order(Column("startedAt").desc)
                .fetchAll(db)
        }
    }

    public func updateDuration(_ id: Int64, duration: Double) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE recording SET duration = ? WHERE id = ?", arguments: [duration, id])
        }
    }

    /// Records that the raw files were replaced by compressed ones.
    public func markCompressed(_ id: Int64, micPath: String?, systemPath: String?, sizeBytes: Int64) throws {
        try database.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE recording SET micPath = ?, systemPath = ?, sizeBytes = ?, compressed = 1 WHERE id = ?",
                arguments: [micPath, systemPath, sizeBytes, id]
            )
        }
    }

    public func updateSize(_ id: Int64, sizeBytes: Int64) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE recording SET sizeBytes = ? WHERE id = ?", arguments: [sizeBytes, id])
        }
    }

    /// Total bytes of retained audio.
    public func totalSize() throws -> Int64 {
        try database.dbWriter.read { db in
            try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(sizeBytes), 0) FROM recording") ?? 0
        }
    }

    public func delete(_ id: Int64) throws {
        try database.dbWriter.write { db in
            _ = try Recording.deleteOne(db, key: id)
        }
    }
}
