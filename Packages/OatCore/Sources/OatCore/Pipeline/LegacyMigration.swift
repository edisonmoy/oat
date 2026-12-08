import Foundation

/// Moves data from where version 0.1 kept it (the app's sandbox container)
/// to the shared data root, once.
public enum LegacyMigration {
    public struct Result: Equatable, Sendable {
        public var movedDatabase: Bool
        public var movedRecordings: Int
    }

    /// Copies `oat.sqlite` (with its WAL files) and the recordings folder from
    /// `legacyRoot` to `root` when `root` has no database yet. The old copy is
    /// left in place as a backup. Returns nil when there was nothing to do.
    @discardableResult
    public static func run(from legacyRoot: URL, to root: URL, fileManager: FileManager = .default) throws -> Result? {
        let oldDB = OatPaths.databaseURL(root: legacyRoot)
        let newDB = OatPaths.databaseURL(root: root)
        guard fileManager.fileExists(atPath: oldDB.path), !fileManager.fileExists(atPath: newDB.path) else { return nil }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: oldDB.path + suffix)
            guard fileManager.fileExists(atPath: src.path) else { continue }
            try fileManager.copyItem(at: src, to: URL(fileURLWithPath: newDB.path + suffix))
        }
        var moved = 0
        let oldRecordings = OatPaths.recordingsDirectory(root: legacyRoot)
        let newRecordings = OatPaths.recordingsDirectory(root: root)
        if let entries = try? fileManager.contentsOfDirectory(atPath: oldRecordings.path) {
            try fileManager.createDirectory(at: newRecordings, withIntermediateDirectories: true)
            for name in entries where !name.hasPrefix(".") {
                let dest = newRecordings.appendingPathComponent(name)
                guard !fileManager.fileExists(atPath: dest.path) else { continue }
                try fileManager.copyItem(at: oldRecordings.appendingPathComponent(name), to: dest)
                moved += 1
            }
        }
        return Result(movedDatabase: true, movedRecordings: moved)
    }
}
