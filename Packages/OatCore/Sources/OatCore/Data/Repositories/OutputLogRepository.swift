import Foundation
import GRDB

public struct OutputLogRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func record(_ log: OutputLog) throws -> OutputLog {
        try database.dbWriter.write { db in
            var copy = log
            try copy.insert(db)
            return copy
        }
    }

    /// Newest first.
    public func forMeeting(_ meetingId: Int64) throws -> [OutputLog] {
        try database.dbWriter.read { db in
            try OutputLog.filter(Column("meetingId") == meetingId)
                .order(Column("createdAt").desc, Column("id").desc)
                .fetchAll(db)
        }
    }

    /// The most recent successful push of a meeting to `target`, if any.
    public func lastSuccess(meetingId: Int64, target: String) throws -> OutputLog? {
        try database.dbWriter.read { db in
            try OutputLog
                .filter(Column("meetingId") == meetingId && Column("target") == target)
                .filter(Column("status") == OutputLog.Status.ok.rawValue)
                .order(Column("createdAt").desc, Column("id").desc)
                .fetchOne(db)
        }
    }
}
