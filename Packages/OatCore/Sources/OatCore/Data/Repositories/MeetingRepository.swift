import Foundation
import GRDB

public struct MeetingRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func create(
        title: String = "Untitled meeting",
        startedAt: Date = Date(),
        status: MeetingStatus = .ready,
        sourceApp: String? = nil,
        calendarEventId: String? = nil,
        folderId: Int64? = nil
    ) throws -> Meeting {
        try database.dbWriter.write { db in
            var meeting = Meeting(
                title: title,
                startedAt: startedAt,
                folderId: folderId,
                calendarEventId: calendarEventId,
                status: status,
                sourceApp: sourceApp
            )
            try meeting.insert(db)
            return meeting
        }
    }

    public func all() throws -> [Meeting] {
        try database.dbWriter.read { db in
            try Meeting.order(Column("startedAt").desc).fetchAll(db)
        }
    }

    public func find(_ id: Int64) throws -> Meeting? {
        try database.dbWriter.read { db in try Meeting.fetchOne(db, key: id) }
    }

    public func find(uid: String) throws -> Meeting? {
        try database.dbWriter.read { db in
            try Meeting.filter(Column("uid") == uid).fetchOne(db)
        }
    }

    public func updateTitle(_ id: Int64, title: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET title = ? WHERE id = ?", arguments: [title, id])
        }
    }

    public func setFolder(_ id: Int64, folderId: Int64?) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET folderId = ? WHERE id = ?", arguments: [folderId, id])
        }
    }

    public func setTemplate(_ id: Int64, templateId: Int64?) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET templateId = ? WHERE id = ?", arguments: [templateId, id])
        }
    }

    public func setCalendarEvent(_ id: Int64, eventId: String?) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET calendarEventId = ? WHERE id = ?", arguments: [eventId, id])
        }
    }

    public func setStatus(_ id: Int64, _ status: MeetingStatus, error: String? = nil) throws {
        try database.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE meeting SET status = ?, processingError = ? WHERE id = ?",
                arguments: [status.rawValue, error, id]
            )
        }
    }

    public func setEnded(_ id: Int64, at date: Date) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET endedAt = ? WHERE id = ?", arguments: [date, id])
        }
    }

    public func markSynced(_ id: Int64, at date: Date) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "UPDATE meeting SET syncedAt = ? WHERE id = ?", arguments: [date, id])
        }
    }

    /// Meetings changed since they were last uploaded (or never uploaded).
    public func needingSync() throws -> [Meeting] {
        try database.dbWriter.read { db in
            try Meeting
                .filter(Column("status") == MeetingStatus.ready.rawValue)
                .filter(Column("syncedAt") == nil || Column("updatedAt") > Column("syncedAt"))
                .order(Column("startedAt"))
                .fetchAll(db)
        }
    }

    /// Meetings left in `recording`/`processing` by a crash or quit. Called at
    /// launch so they can be resumed or marked failed.
    public func interrupted() throws -> [Meeting] {
        try database.dbWriter.read { db in
            try Meeting
                .filter([MeetingStatus.recording.rawValue, MeetingStatus.processing.rawValue].contains(Column("status")))
                .fetchAll(db)
        }
    }

    public func delete(_ id: Int64) throws {
        try database.dbWriter.write { db in
            _ = try Meeting.deleteOne(db, key: id)
        }
    }
}
