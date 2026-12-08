import Foundation
import GRDB

public struct FolderRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    @discardableResult
    public func create(name: String) throws -> Folder {
        try database.dbWriter.write { db in
            var folder = Folder(name: name)
            try folder.insert(db)
            return folder
        }
    }

    public func all() throws -> [Folder] {
        try database.dbWriter.read { db in
            try Folder.order(Column("name")).fetchAll(db)
        }
    }

    /// Case-insensitive lookup by name.
    public func named(_ name: String) throws -> Folder? {
        try database.dbWriter.read { db in
            try Folder.filter(sql: "lower(name) = lower(?)", arguments: [name]).fetchOne(db)
        }
    }

    /// Returns the folder called `name`, creating it if needed.
    public func findOrCreate(name: String) throws -> Folder {
        if let existing = try named(name) { return existing }
        return try create(name: name)
    }

    public func delete(_ id: Int64) throws {
        try database.dbWriter.write { db in
            _ = try Folder.deleteOne(db, key: id)
        }
    }
}
