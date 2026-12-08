// oat-mcp: Oat's MCP server over stdio.
//
// Gives Claude Code, Claude Desktop, Cursor and other MCP clients read-only
// access to your meetings. It reads the same database as the Oat app, so it
// works whether or not the app is running.
//
//   claude mcp add oat -- /Applications/Oat.app/Contents/MacOS/oat-mcp
//
// Options:
//   --db <path>     Use this database file instead of Oat's shared one.
//   --check         Print where the database is and how many meetings it holds, then exit.
//   --version       Print the version and exit.
//
// stdout carries the MCP protocol; diagnostics go to stderr.

import Foundation
import MCP
import OatCore
import OatMCP
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

func stderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

if args.contains("--version") {
    print("oat-mcp \(OatMCPService.version)")
    exit(0)
}

let root = OatPaths.root()
let dbURL = option("--db").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    ?? ProcessInfo.processInfo.environment["OAT_DB"].map { URL(fileURLWithPath: $0) }
    ?? OatPaths.databaseURL(root: root)

let database: AppDatabase
do {
    database = try AppDatabase.openReadOnly(at: dbURL)
} catch {
    stderr("oat-mcp: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
    exit(1)
}

/// On-device sentence embeddings (macOS), matching what the app stores.
struct SystemEmbedder: Embedder {
    #if canImport(NaturalLanguage)
    nonisolated(unsafe) static let embedding = NLEmbedding.sentenceEmbedding(for: .english)
    #endif

    func embed(_ text: String) -> [Float] {
        #if canImport(NaturalLanguage)
        guard let vector = Self.embedding?.vector(for: text) else { return [] }
        return vector.map { Float($0) }
        #else
        return []
        #endif
    }
}

if args.contains("--check") {
    let count = (try? MeetingRepository(database: database).all().count) ?? 0
    print("Database: \(dbURL.path)")
    print("Meetings: \(count)")
    print("Semantic search: \(SystemEmbedder().embed("hello").isEmpty ? "unavailable" : "available")")
    exit(0)
}

let service = OatMCPService(database: database, root: dbURL.deletingLastPathComponent(), embedder: SystemEmbedder())
let server = await service.makeServer()
do {
    try await server.start(transport: StdioTransport())
    await server.waitUntilCompleted()
} catch {
    stderr("oat-mcp: \(error)")
    exit(1)
}
