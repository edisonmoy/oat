import Foundation
import GRDB

/// One push of a meeting to an integration, successful or not.
public struct OutputLog: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public enum Status: String, Codable, Sendable { case ok, failed }

    public var id: Int64?
    public var meetingId: Int64
    public var target: String
    public var status: String
    public var url: String?
    public var detail: String?
    public var createdAt: Date

    public static let databaseTableName = "outputLog"

    public init(id: Int64? = nil, meetingId: Int64, target: String, status: Status,
                url: String? = nil, detail: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.meetingId = meetingId
        self.target = target
        self.status = status.rawValue
        self.url = url
        self.detail = detail
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
