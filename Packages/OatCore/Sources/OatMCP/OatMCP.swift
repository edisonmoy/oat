import Foundation
import MCP
import OatCore

/// Oat's MCP server: read-only access to meetings, notes, transcripts,
/// recordings, people and insights.
///
/// The same tool set serves two transports: stdio (`oat-mcp`, for Claude Code,
/// Claude Desktop, Cursor and local agents) and Streamable HTTP (the cloud
/// service, for remote agents). Keeping one definition means the two can't
/// drift apart.
public struct OatMCPService: Sendable {
    public static let serverName = "oat"
    public static let version = "0.2.0"

    public let database: AppDatabase
    /// Data root, for resolving recording paths. nil where there's no local audio (cloud).
    public let root: URL?
    public let embedder: any Embedder

    public init(database: AppDatabase, root: URL?, embedder: any Embedder = UnimplementedEmbedder()) {
        self.database = database
        self.root = root
        self.embedder = embedder
    }

    public static let instructions = """
    Oat is the user's meeting recorder. Use these tools to find meetings and \
    read their notes and transcripts. Typical flow: search_meetings or \
    list_meetings to find ids, then get_meeting for notes and get_transcript \
    for what was said. Transcript lines are "[mm:ss] Me: …" (the user) and \
    "Them: …" (everyone else on the call). Dates are ISO 8601; date-only \
    values like 2026-03-01 are accepted for from/to.
    """

    /// A configured MCP `Server` with every handler registered. Start it on a transport.
    public func makeServer() async -> Server {
        let server = Server(
            name: Self.serverName,
            version: Self.version,
            title: "Oat meetings",
            instructions: Self.instructions,
            capabilities: Server.Capabilities(
                prompts: .init(listChanged: false),
                resources: .init(subscribe: false, listChanged: false),
                tools: .init(listChanged: false)
            )
        )
        let service = self
        await server.withMethodHandler(ListTools.self) { _ in
            ListTools.Result(tools: OatTools.definitions)
        }
        await server.withMethodHandler(CallTool.self) { params in
            await service.call(name: params.name, arguments: params.arguments ?? [:])
        }
        await server.withMethodHandler(ListResources.self) { _ in
            try service.listResources()
        }
        await server.withMethodHandler(ListResourceTemplates.self) { _ in
            ListResourceTemplates.Result(templates: OatResources.templates)
        }
        await server.withMethodHandler(ReadResource.self) { params in
            try service.readResource(uri: params.uri)
        }
        await server.withMethodHandler(ListPrompts.self) { _ in
            ListPrompts.Result(prompts: OatPrompts.definitions)
        }
        await server.withMethodHandler(GetPrompt.self) { params in
            try service.prompt(name: params.name, arguments: params.arguments ?? [:])
        }
        return server
    }

    // MARK: - Tools

    // Runs a tool: a dispatch over the tool names. Errors come back as
    // `isError` results (not protocol errors), so the calling model can read
    // them and correct itself.
    // swiftlint:disable:next cyclomatic_complexity
    public func call(name: String, arguments: [String: Value]) async -> CallTool.Result {
        do {
            let args = Arguments(arguments)
            switch name {
            case "list_meetings": return try OatTools.listMeetings(self, args)
            case "get_meeting": return try OatTools.getMeeting(self, args)
            case "get_transcript": return try OatTools.getTranscript(self, args)
            case "search_meetings": return try OatTools.searchMeetings(self, args)
            case "get_recording": return try OatTools.getRecording(self, args)
            case "list_folders": return try OatTools.listFolders(self, args)
            case "list_people": return try OatTools.listPeople(self, args)
            case "list_companies": return try OatTools.listCompanies(self, args)
            case "get_insights": return try OatTools.getInsights(self, args)
            case "list_action_items": return try OatTools.listActionItems(self, args)
            default:
                return .init(content: [.text(text: "Unknown tool: \(name)", annotations: nil, _meta: nil)], isError: true)
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return .init(content: [.text(text: message, annotations: nil, _meta: nil)], isError: true)
        }
    }

    /// Resolves a meeting from `id` (integer) or `uid` (string).
    func meetingId(_ args: Arguments) throws -> Int64 {
        if let id = args.int("id") ?? args.int("meeting_id") { return Int64(id) }
        if let uid = args.string("uid") ?? args.string("id") {
            if let id = Int64(uid) { return id }
            if let meeting = try MeetingRepository(database: database).find(uid: uid), let id = meeting.id { return id }
            throw OatError.notFound("meeting \(uid)")
        }
        throw OatError.invalidArgument("Pass the meeting's id (from list_meetings or search_meetings).")
    }
}

/// Typed access to tool arguments, tolerant of how different clients encode
/// numbers (some send "5" or 5.0 for an integer).
struct Arguments {
    let values: [String: Value]

    init(_ values: [String: Value]) { self.values = values }

    func string(_ key: String) -> String? {
        guard let value = values[key] else { return nil }
        switch value {
        case .string(let s): return s.isEmpty ? nil : s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        default: return nil
        }
    }

    func int(_ key: String) -> Int? {
        guard let value = values[key] else { return nil }
        switch value {
        case .int(let i): return i
        case .double(let d) where d == d.rounded(): return Int(d)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    func double(_ key: String) -> Double? {
        guard let value = values[key] else { return nil }
        switch value {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    func bool(_ key: String) -> Bool? {
        guard let value = values[key] else { return nil }
        switch value {
        case .bool(let b): return b
        case .string(let s):
            if ["true", "1", "yes"].contains(s.lowercased()) { return true }
            return ["false", "0", "no"].contains(s.lowercased()) ? false : nil
        case .int(let i): return i != 0
        default: return nil
        }
    }

    /// ISO 8601 timestamp or a plain date (YYYY-MM-DD, local midnight).
    func date(_ key: String) throws -> Date? {
        guard let text = string(key) else { return nil }
        if let date = Arguments.parseDate(text) { return date }
        throw OatError.invalidArgument("\(key) must be an ISO 8601 date, e.g. 2026-03-01 or 2026-03-01T09:00:00Z (got \(text)).")
    }

    static func parseDate(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime]
        if let d = full.date(from: text) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: text) { return d }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = .current
        day.dateFormat = "yyyy-MM-dd"
        if let d = day.date(from: text) { return d }
        day.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return day.date(from: text)
    }
}
