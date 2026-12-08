import Foundation
import GRDB

public struct EmbeddingRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    /// Atomically replaces all embeddings for a given source.
    public func replaceAll(sourceKind: String, sourceId: Int64, records: [EmbeddingRecord]) throws {
        try database.dbWriter.write { db in
            try EmbeddingRecord
                .filter(Column("sourceKind") == sourceKind && Column("sourceId") == sourceId)
                .deleteAll(db)
            for var rec in records {
                try rec.insert(db)
            }
        }
    }

    /// Atomically replaces every embedding of `sourceKind` for a meeting.
    public func replaceAll(sourceKind: String, meetingId: Int64, records: [EmbeddingRecord]) throws {
        try database.dbWriter.write { db in
            try EmbeddingRecord
                .filter(Column("sourceKind") == sourceKind && Column("meetingId") == meetingId)
                .deleteAll(db)
            for var rec in records {
                try rec.insert(db)
            }
        }
    }

    public func deleteForSource(kind: String, sourceId: Int64) throws {
        try database.dbWriter.write { db in
            try EmbeddingRecord
                .filter(Column("sourceKind") == kind && Column("sourceId") == sourceId)
                .deleteAll(db)
        }
    }

    public func deleteForMeeting(_ meetingId: Int64) throws {
        try database.dbWriter.write { db in
            try EmbeddingRecord.filter(Column("meetingId") == meetingId).deleteAll(db)
        }
    }

    public func allForMeeting(_ meetingId: Int64) throws -> [EmbeddingRecord] {
        try database.dbWriter.read { db in
            try EmbeddingRecord.filter(Column("meetingId") == meetingId).fetchAll(db)
        }
    }

    public func all() throws -> [EmbeddingRecord] {
        try database.dbWriter.read { db in
            try EmbeddingRecord.fetchAll(db)
        }
    }
}
