import Foundation
import GRDB

public struct NoteRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    /// Returns the raw note for a meeting, creating an empty one if needed.
    public func rawNote(for meetingId: Int64) throws -> Note {
        try database.dbWriter.write { db in
            if let existing = try Note
                .filter(Column("meetingId") == meetingId && Column("kind") == Note.Kind.raw.rawValue)
                .fetchOne(db) {
                return existing
            }
            var note = Note(meetingId: meetingId, kind: Note.Kind.raw.rawValue, contentMarkdown: "", updatedAt: Date())
            try note.insert(db)
            return note
        }
    }

    /// The note of `kind` for a meeting, without creating one.
    public func note(for meetingId: Int64, kind: Note.Kind) throws -> Note? {
        try database.dbWriter.read { db in
            try Note.filter(Column("meetingId") == meetingId && Column("kind") == kind.rawValue).fetchOne(db)
        }
    }

    /// Upserts the raw note content for a meeting.
    public func saveRawNote(meetingId: Int64, markdown: String) throws {
        try save(meetingId: meetingId, kind: .raw, markdown: markdown)
    }

    /// Returns the AI-enhanced note for a meeting, if one has been generated.
    public func enhancedNote(for meetingId: Int64) throws -> Note? {
        try note(for: meetingId, kind: .enhanced)
    }

    /// Upserts the AI-enhanced note content for a meeting.
    public func saveEnhancedNote(meetingId: Int64, markdown: String) throws {
        try save(meetingId: meetingId, kind: .enhanced, markdown: markdown)
    }

    @discardableResult
    public func save(meetingId: Int64, kind: Note.Kind, markdown: String) throws -> Note {
        try database.dbWriter.write { db in
            if var note = try Note
                .filter(Column("meetingId") == meetingId && Column("kind") == kind.rawValue)
                .fetchOne(db) {
                // Skip no-op writes so autosave doesn't churn updatedAt (and sync).
                guard note.contentMarkdown != markdown else { return note }
                note.contentMarkdown = markdown
                note.updatedAt = Date()
                try note.update(db)
                return note
            }
            var note = Note(meetingId: meetingId, kind: kind.rawValue, contentMarkdown: markdown, updatedAt: Date())
            try note.insert(db)
            return note
        }
    }
}
