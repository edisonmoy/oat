import Foundation
import GRDB
import OatCore

/// Public share links: an unguessable token per shared meeting.
public struct ShareStore: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) throws {
        self.database = database
        try database.dbWriter.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS cloudShare (
                    uid TEXT PRIMARY KEY NOT NULL,
                    token TEXT NOT NULL UNIQUE,
                    createdAt DATETIME NOT NULL
                )
                """)
        }
    }

    /// The meeting's share token, created on first use. Sharing again returns the same link.
    public func share(uid: String) throws -> String {
        try database.dbWriter.write { db in
            if let existing = try String.fetchOne(db, sql: "SELECT token FROM cloudShare WHERE uid = ?", arguments: [uid]) {
                return existing
            }
            let token = Self.newToken()
            try db.execute(sql: "INSERT INTO cloudShare (uid, token, createdAt) VALUES (?, ?, ?)",
                           arguments: [uid, token, Date()])
            return token
        }
    }

    public func unshare(uid: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM cloudShare WHERE uid = ?", arguments: [uid])
        }
    }

    public func uid(forToken token: String) throws -> String? {
        try database.dbWriter.read { db in
            try String.fetchOne(db, sql: "SELECT uid FROM cloudShare WHERE token = ?", arguments: [token])
        }
    }

    /// 128 random bits, URL-safe.
    static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
