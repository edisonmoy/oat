import Foundation
import GRDB

public struct Attendee: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var meetingId: Int64
    public var name: String
    public var email: String?

    public static let databaseTableName = "attendee"

    public init(id: Int64? = nil, meetingId: Int64, name: String, email: String? = nil) {
        self.id = id
        self.meetingId = meetingId
        self.name = name
        self.email = email
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
