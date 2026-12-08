import Foundation
import GRDB

public struct InsightRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    public func save(_ insight: MeetingInsight) throws {
        try database.dbWriter.write { db in try insight.save(db) }
    }

    public func forMeeting(_ meetingId: Int64) throws -> MeetingInsight? {
        try database.dbWriter.read { db in try MeetingInsight.fetchOne(db, key: meetingId) }
    }
}
