import Foundation

/// Where Oat keeps its data.
///
/// The app, `oat-mcp` and `oatctl` share one folder, so the MCP server can read
/// meetings whether or not the app is running:
///
///     ~/Library/Application Support/Oat/
///         oat.sqlite          meetings, notes, transcripts (SQLite, WAL)
///         recordings/<id>/    mic + system audio per meeting
///
/// The app isn't sandboxed, so any process the user runs can read this folder
/// without macOS asking for access to another app's data.
/// `OAT_HOME` overrides the root everywhere (tests, Linux, custom setups).
public enum OatPaths {
    public static let databaseFileName = "oat.sqlite"
    /// Bundle id of the app, whose old sandbox container may hold data to migrate.
    public static let appBundleId = "com.oat.Oat"

    /// The data root: `OAT_HOME`, else `~/Library/Application Support/Oat`
    /// (macOS) or `$XDG_DATA_HOME/oat` / `~/.local/share/oat` (Linux).
    public static func root(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        if let home = environment["OAT_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true)
        }
        #if os(macOS)
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Oat", isDirectory: true)
        #else
        let base = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return base.appendingPathComponent("oat", isDirectory: true)
        #endif
    }

    /// Where versions up to 0.1 kept data, inside the app's sandbox container.
    public static func legacySandboxRoot(home: URL) -> URL {
        home.appendingPathComponent("Library/Containers/\(appBundleId)/Data/Library/Application Support/Oat", isDirectory: true)
    }

    public static func databaseURL(root: URL) -> URL {
        root.appendingPathComponent(databaseFileName)
    }

    public static func recordingsDirectory(root: URL) -> URL {
        root.appendingPathComponent("recordings", isDirectory: true)
    }

    /// Resolves a recording path stored in the database (relative to the
    /// recordings directory, or absolute for older rows).
    public static func resolveRecordingPath(_ stored: String, root: URL) -> URL {
        if stored.hasPrefix("/") { return URL(fileURLWithPath: stored) }
        return recordingsDirectory(root: root).appendingPathComponent(stored)
    }

}
