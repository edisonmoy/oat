import Foundation
import GRDB

public struct Note: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    /// A note is either the user's `raw` jottings or the AI `enhanced` version.
    public enum Kind: String, Codable, Sendable {
        case raw
        case enhanced
    }

    public var id: Int64?
    public var meetingId: Int64
    public var kind: String
    public var contentMarkdown: String
    public var updatedAt: Date

    public static let databaseTableName = "note"

    public init(id: Int64? = nil, meetingId: Int64, kind: String, contentMarkdown: String, updatedAt: Date) {
        self.id = id
        self.meetingId = meetingId
        self.kind = kind
        self.contentMarkdown = contentMarkdown
        self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
