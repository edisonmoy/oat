import Foundation
import GRDB

public struct EmbeddingRecord: Codable, Identifiable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var sourceKind: String  // "note" | "transcript"
    public var sourceId: Int64
    public var meetingId: Int64
    public var chunkIndex: Int
    public var chunkText: String
    public var vector: Data        // Float32 values, little-endian IEEE 754

    public static let databaseTableName = "embedding"

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public init(sourceKind: String, sourceId: Int64, meetingId: Int64,
                chunkIndex: Int, chunkText: String, vector: [Float]) {
        self.id = nil
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        self.meetingId = meetingId
        self.chunkIndex = chunkIndex
        self.chunkText = chunkText
        self.vector = vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public func toFloatArray() -> [Float] {
        vector.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}
