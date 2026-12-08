import Foundation
import GRDB

public struct ChatRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func insert(_ message: ChatMessage) throws -> ChatMessage {
        try database.dbWriter.write { db in
            var msg = message
            try msg.insert(db)
            return msg
        }
    }

    public func messages(scopeKind: String, scopeId: Int64?) throws -> [ChatMessage] {
        try database.dbWriter.read { db in
            try ChatMessage
                .filter(Column("scopeKind") == scopeKind && Column("scopeId") == scopeId)
                .order(Column("createdAt"))
                .fetchAll(db)
        }
    }

    public func deleteAll(scopeKind: String, scopeId: Int64?) throws {
        try database.dbWriter.write { db in
            try ChatMessage
                .filter(Column("scopeKind") == scopeKind && Column("scopeId") == scopeId)
                .deleteAll(db)
        }
    }
}
