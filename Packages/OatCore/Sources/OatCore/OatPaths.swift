import Foundation

/// Where Oat keeps its data.
///
/// On macOS the app, `oat-mcp` and `oatctl` share an App Group container, so
/// the MCP server can read meetings without the app running:
///
///     ~/Library/Group Containers/<TEAMID>.com.oat.shared/Oat/
///         oat.sqlite          meetings, notes, transcripts (SQLite, WAL)
///         recordings/<id>/    mic + system audio per meeting
///
/// `OAT_HOME` overrides the root everywhere (tests, Linux, custom setups).
public enum OatPaths {
    /// The App Group suffix. Signed builds prefix it with the team ID.
    public static let appGroupSuffix = "com.oat.shared"
    public static let databaseFileName = "oat.sqlite"

    /// The data root. Resolution order:
    /// 1. `OAT_HOME` environment variable
    /// 2. macOS: the App Group container (`appGroup`, or the first container in
    ///    `~/Library/Group Containers` whose name ends in `com.oat.shared`)
    /// 3. `~/Library/Application Support/Oat` (macOS) or `~/.local/share/oat`
    public static func root(
        appGroup: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        if let home = environment["OAT_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true)
        }
        #if os(macOS)
        if let appGroup,
           let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return container.appendingPathComponent("Oat", isDirectory: true)
        }
        if let found = discoverGroupContainer(fileManager: fileManager) {
            return found.appendingPathComponent("Oat", isDirectory: true)
        }
        let support = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Oat", isDirectory: true)
        return support
        #else
        let base = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return base.appendingPathComponent("oat", isDirectory: true)
        #endif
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

    #if os(macOS)
    /// The group container for `*com.oat.shared`, if one exists. Lets CLI tools
    /// that aren't signed into the group still find the app's database.
    static func discoverGroupContainer(fileManager: FileManager) -> URL? {
        let groups = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers")
        guard let names = try? fileManager.contentsOfDirectory(atPath: groups.path) else { return nil }
        let matches = names.filter { $0 == appGroupSuffix || $0.hasSuffix("." + appGroupSuffix) }.sorted()
        for name in matches {
            let candidate = groups.appendingPathComponent(name)
            if fileManager.fileExists(atPath: candidate.appendingPathComponent("Oat/\(databaseFileName)").path) {
                return candidate
            }
        }
        return matches.first.map { groups.appendingPathComponent($0) }
    }
    #endif
}
