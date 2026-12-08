import Foundation
import GRDB

/// Owns the SQLite connection and schema migrations.
///
/// The app opens the shared database read-write with `openShared(at:)`. Other
/// processes (`oat-mcp`, `oatctl stats`) open it with `openReadOnly(at:)`.
/// Both use a WAL-mode `DatabasePool`, so readers never block the app while
/// it records.
public final class AppDatabase: @unchecked Sendable {
    public let dbWriter: any DatabaseWriter

    /// Opens `dbWriter` and runs any pending migrations.
    public init(_ dbWriter: any DatabaseWriter) throws {
        self.dbWriter = dbWriter
        try Self.migrator.migrate(dbWriter)
    }

    /// Wraps a connection without migrating. Used for read-only readers, which
    /// must never change the schema.
    private init(unmigrated dbWriter: any DatabaseWriter) {
        self.dbWriter = dbWriter
    }

    /// Opens (creating if needed) the database file at `url` for reading and writing.
    public static func openShared(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        var config = Configuration()
        config.busyMode = .timeout(5)
        let pool = try DatabasePool(path: url.path, configuration: config)
        return try AppDatabase(pool)
    }

    /// Opens an existing database read-only. Throws `OatError.databaseNotFound`
    /// when there's no file, and `OatError.schemaTooNew` when the file was
    /// written by a newer Oat than this binary understands.
    public static func openReadOnly(at url: URL) throws -> AppDatabase {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OatError.databaseNotFound(url.path)
        }
        var config = Configuration()
        config.readonly = true
        config.busyMode = .timeout(5)
        let pool = try DatabasePool(path: url.path, configuration: config)
        let applied = try pool.read { db in try migrator.appliedIdentifiers(db) }
        let known = Set(migrator.migrations)
        if !applied.isSubset(of: known) {
            throw OatError.schemaTooNew
        }
        return AppDatabase(unmigrated: pool)
    }

    /// An empty in-memory database with the full schema. For tests and previews.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    // MARK: - Schema

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        // No `eraseDatabaseOnSchemaChange`: the database is shared with
        // oat-mcp and holds real meetings even in debug builds.

        migrator.registerMigration("v1_core") { db in
            try db.create(table: "folder") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("parentId", .integer).references("folder", onDelete: .setNull)
            }

            try db.create(table: "template") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("systemPrompt", .text).notNull().defaults(to: "")
                t.column("outputSchema", .text)
            }

            try db.create(table: "meeting") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull().defaults(to: "Untitled meeting")
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime)
                t.column("templateId", .integer).references("template", onDelete: .setNull)
                t.column("folderId", .integer).references("folder", onDelete: .setNull)
                t.column("language", .text)
            }

            try db.create(table: "note") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("meetingId", .integer).notNull()
                    .references("meeting", onDelete: .cascade)
                t.column("kind", .text).notNull() // "raw" | "enhanced"
                t.column("contentMarkdown", .text).notNull().defaults(to: "")
                t.column("updatedAt", .datetime).notNull()
                t.uniqueKey(["meetingId", "kind"])
            }
        }

        migrator.registerMigration("v2_search") { db in
            try db.create(virtualTable: "meeting_ft", using: FTS5()) { t in
                t.synchronize(withTable: "meeting")
                t.column("title")
            }
            try db.create(virtualTable: "note_ft", using: FTS5()) { t in
                t.synchronize(withTable: "note")
                t.column("contentMarkdown")
            }
        }

        migrator.registerMigration("v3_recordings") { db in
            try db.create(table: "recording") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("meetingId", .integer).notNull().references("meeting", onDelete: .cascade)
                t.column("micPath", .text)
                t.column("systemPath", .text)
                t.column("duration", .double)
                t.column("startedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v4_transcripts") { db in
            try db.create(table: "transcriptSegment") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("meetingId", .integer).notNull().references("meeting", onDelete: .cascade)
                t.column("speaker", .text).notNull()
                t.column("startTime", .double).notNull()
                t.column("endTime", .double).notNull()
                t.column("text", .text).notNull()
            }
            try db.create(virtualTable: "transcriptSegment_ft", using: FTS5()) { t in
                t.synchronize(withTable: "transcriptSegment")
                t.column("text")
            }
        }

        migrator.registerMigration("v5_calendar") { db in
            try db.create(table: "attendee") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("meetingId", .integer).notNull().references("meeting", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("email", .text)
            }
            try db.alter(table: "meeting") { t in
                t.add(column: "calendarEventId", .text)
            }
        }

        migrator.registerMigration("v6_embeddings") { db in
            try db.create(table: "embedding") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sourceKind", .text).notNull()
                t.column("sourceId", .integer).notNull()
                t.column("meetingId", .integer).notNull().references("meeting", onDelete: .cascade)
                t.column("chunkIndex", .integer).notNull().defaults(to: 0)
                t.column("chunkText", .text).notNull()
                t.column("vector", .blob).notNull()
                t.uniqueKey(["sourceKind", "sourceId", "chunkIndex"])
            }
            try db.create(index: "embedding_meetingId", on: "embedding", columns: ["meetingId"])
        }

        migrator.registerMigration("v7_chat") { db in
            try db.create(table: "chatMessage") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scopeKind", .text).notNull()
                t.column("scopeId", .integer)
                t.column("role", .text).notNull()
                t.column("content", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(
                index: "chatMessage_scope",
                on: "chatMessage",
                columns: ["scopeKind", "scopeId", "createdAt"]
            )
        }

        migrator.registerMigration("v8_parity") { db in
            // Meeting lifecycle, sync identity and where the audio came from.
            try db.alter(table: "meeting") { t in
                t.add(column: "uid", .text)
                t.add(column: "status", .text).notNull().defaults(to: MeetingStatus.ready.rawValue)
                t.add(column: "processingError", .text)
                t.add(column: "sourceApp", .text)
                t.add(column: "updatedAt", .datetime)
                t.add(column: "syncedAt", .datetime)
            }
            try db.execute(sql: """
                UPDATE meeting SET uid = lower(hex(randomblob(16))) WHERE uid IS NULL;
                UPDATE meeting SET updatedAt = startedAt WHERE updatedAt IS NULL;
                """)
            try db.create(index: "meeting_uid", on: "meeting", columns: ["uid"], unique: true)
            try db.create(index: "meeting_startedAt", on: "meeting", columns: ["startedAt"])
            try db.create(index: "transcriptSegment_meeting", on: "transcriptSegment", columns: ["meetingId", "startTime"])
            try db.create(index: "attendee_meeting", on: "attendee", columns: ["meetingId"])
            try db.create(index: "attendee_email", on: "attendee", columns: ["email"])

            // Templates vs. recipes (saved Ask-AI prompts), and which are built in.
            try db.alter(table: "template") { t in
                t.add(column: "kind", .text).notNull().defaults(to: TemplateKind.template.rawValue)
                t.add(column: "isBuiltIn", .boolean).notNull().defaults(to: false)
            }
            try db.execute(
                sql: "UPDATE template SET isBuiltIn = 1 WHERE name IN ('1:1', 'Standup', 'Customer discovery', 'Interview')"
            )

            try db.alter(table: "recording") { t in
                t.add(column: "sizeBytes", .integer)
                t.add(column: "compressed", .boolean).notNull().defaults(to: false)
            }

            // One row per push to an integration (Notion, Slack, webhook, …).
            try db.create(table: "outputLog") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("meetingId", .integer).notNull().references("meeting", onDelete: .cascade)
                t.column("target", .text).notNull()
                t.column("status", .text).notNull()
                t.column("url", .text)
                t.column("detail", .text)
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(index: "outputLog_meeting", on: "outputLog", columns: ["meetingId", "createdAt"])

            // Analysis computed after each meeting.
            try db.create(table: "meetingInsight") { t in
                t.primaryKey("meetingId", .integer).references("meeting", onDelete: .cascade)
                t.column("talkSecondsMe", .double).notNull().defaults(to: 0)
                t.column("talkSecondsThem", .double).notNull().defaults(to: 0)
                t.column("wordsMe", .integer).notNull().defaults(to: 0)
                t.column("wordsThem", .integer).notNull().defaults(to: 0)
                t.column("sentiment", .double).notNull().defaults(to: 0)
                t.column("sentimentLabel", .text).notNull().defaults(to: "neutral")
                t.column("actionItemsJSON", .text).notNull().defaults(to: "[]")
                t.column("openActionItems", .integer).notNull().defaults(to: 0)
                t.column("topicsJSON", .text).notNull().defaults(to: "[]")
                t.column("computedAt", .datetime).notNull()
            }

            // Keep meeting.updatedAt current whenever anything that belongs to
            // the meeting changes, so sync knows what to upload.
            let now = "strftime('%Y-%m-%d %H:%M:%f', 'now')"
            for table in ["note", "transcriptSegment", "attendee"] {
                for (event, row) in [("INSERT", "NEW"), ("UPDATE", "NEW"), ("DELETE", "OLD")] {
                    try db.execute(sql: """
                        CREATE TRIGGER \(table)_touch_\(event.lowercased()) AFTER \(event) ON \(table)
                        BEGIN
                            UPDATE meeting SET updatedAt = \(now) WHERE id = \(row).meetingId;
                        END
                        """)
                }
            }
            try db.execute(sql: """
                CREATE TRIGGER meeting_touch AFTER UPDATE OF title, endedAt, folderId, status, templateId ON meeting
                BEGIN
                    UPDATE meeting SET updatedAt = \(now) WHERE id = NEW.id;
                END
                """)
        }

        // Version 0.1 stored bare file names ("mic.caf") for recordings in
        // recordings/<meetingId>/. Paths are now relative to recordings/.
        migrator.registerMigration("v9_recording_paths") { db in
            for column in ["micPath", "systemPath"] {
                try db.execute(sql: """
                    UPDATE recording SET \(column) = meetingId || '/' || \(column)
                    WHERE \(column) IS NOT NULL AND \(column) NOT LIKE '%/%'
                    """)
            }
        }

        return migrator
    }
}

public enum OatError: Error, LocalizedError, Equatable {
    case databaseNotFound(String)
    case schemaTooNew
    case notFound(String)
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .databaseNotFound(let path):
            return "No Oat database at \(path). Open Oat once to create it, or pass --db."
        case .schemaTooNew:
            return "The Oat database was written by a newer version of Oat. Update this tool."
        case .notFound(let what):
            return "Not found: \(what)"
        case .invalidArgument(let message):
            return message
        }
    }
}
