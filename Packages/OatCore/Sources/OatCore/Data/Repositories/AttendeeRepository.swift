import Foundation
import GRDB

public struct AttendeeRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func insert(_ attendee: Attendee) throws -> Attendee {
        try database.dbWriter.write { db in
            var att = attendee
            try att.insert(db)
            return att
        }
    }

    public func replaceAll(for meetingId: Int64, attendees: [Attendee]) throws {
        try database.dbWriter.write { db in
            try Attendee.filter(Column("meetingId") == meetingId).deleteAll(db)
            for var att in attendees {
                att.id = nil
                att.meetingId = meetingId
                try att.insert(db)
            }
        }
    }

    public func forMeeting(_ meetingId: Int64) throws -> [Attendee] {
        try database.dbWriter.read { db in
            try Attendee
                .filter(Column("meetingId") == meetingId)
                .order(Column("name"))
                .fetchAll(db)
        }
    }
}
