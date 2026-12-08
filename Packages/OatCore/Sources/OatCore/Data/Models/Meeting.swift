import Foundation
import GRDB

/// Where a meeting is in its lifecycle.
public enum MeetingStatus: String, Codable, Sendable, CaseIterable {
    /// Audio is being captured right now.
    case recording
    /// Capture stopped; transcription, enhancement and indexing are running.
    case processing
    /// Nothing is running. Notes and transcript are whatever was saved.
    case ready
    /// Processing failed. The audio is kept so it can be retried.
    case failed
}

public struct Meeting: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var templateId: Int64?
    public var folderId: Int64?
    public var language: String?
    public var calendarEventId: String?
    /// Stable identity across devices (sync, share links).
    public var uid: String?
    public var status: String
    public var processingError: String?
    /// The app that was using the mic when the meeting was detected (e.g. "Zoom").
    public var sourceApp: String?
    public var updatedAt: Date?
    public var syncedAt: Date?

    public static let databaseTableName = "meeting"

    public init(
        id: Int64? = nil,
        title: String,
        startedAt: Date,
        endedAt: Date? = nil,
        templateId: Int64? = nil,
        folderId: Int64? = nil,
        language: String? = nil,
        calendarEventId: String? = nil,
        uid: String? = nil,
        status: MeetingStatus = .ready,
        processingError: String? = nil,
        sourceApp: String? = nil,
        updatedAt: Date? = nil,
        syncedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.templateId = templateId
        self.folderId = folderId
        self.language = language
        self.calendarEventId = calendarEventId
        self.uid = uid
        self.status = status.rawValue
        self.processingError = processingError
        self.sourceApp = sourceApp
        self.updatedAt = updatedAt
        self.syncedAt = syncedAt
    }

    public var meetingStatus: MeetingStatus { MeetingStatus(rawValue: status) ?? .ready }

    /// Length of the meeting, if it has ended.
    public var duration: TimeInterval? { endedAt.map { $0.timeIntervalSince(startedAt) } }

    public mutating func willInsert(_ db: Database) throws {
        if uid == nil { uid = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
        if updatedAt == nil { updatedAt = Date() }
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
