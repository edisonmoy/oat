import Foundation
import GRDB

/// The audio files for one capture session. Paths are relative to the
/// recordings root (`OatPaths.recordingsDirectory`), e.g. `12/mic.caf`, so the
/// database stays valid if the container moves.
public struct Recording: Codable, Identifiable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var meetingId: Int64
    public var micPath: String?
    public var systemPath: String?
    public var duration: Double?
    public var startedAt: Date
    public var sizeBytes: Int64?
    /// True once the raw capture has been converted to lossless compressed audio.
    public var compressed: Bool

    public static let databaseTableName = "recording"

    public init(
        id: Int64? = nil,
        meetingId: Int64,
        micPath: String?,
        systemPath: String?,
        duration: Double? = nil,
        startedAt: Date,
        sizeBytes: Int64? = nil,
        compressed: Bool = false
    ) {
        self.id = id
        self.meetingId = meetingId
        self.micPath = micPath
        self.systemPath = systemPath
        self.duration = duration
        self.startedAt = startedAt
        self.sizeBytes = sizeBytes
        self.compressed = compressed
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
