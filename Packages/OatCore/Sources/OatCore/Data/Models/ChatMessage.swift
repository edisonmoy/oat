import Foundation
import GRDB

public struct ChatMessage: Codable, Identifiable, Sendable, FetchableRecord, MutablePersistableRecord {
    public enum ScopeKind: String, Codable, Sendable { case meeting, folder, global }
    public enum Role: String, Codable, Sendable { case user, assistant }

    public var id: Int64?
    public var scopeKind: String
    public var scopeId: Int64?
    public var role: String
    public var content: String
    public var createdAt: Date

    public static let databaseTableName = "chatMessage"

    public init(id: Int64? = nil, scopeKind: String, scopeId: Int64?, role: String, content: String, createdAt: Date) {
        self.id = id
        self.scopeKind = scopeKind
        self.scopeId = scopeId
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
