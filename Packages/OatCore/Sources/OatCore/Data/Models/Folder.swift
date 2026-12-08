import Foundation
import GRDB

public struct Folder: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var name: String
    public var parentId: Int64?

    public static let databaseTableName = "folder"

    public init(id: Int64? = nil, name: String, parentId: Int64? = nil) {
        self.id = id
        self.name = name
        self.parentId = parentId
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
