import Foundation
import MCP
import OatCore

enum OatTools {
    // MARK: - Definitions

    static let readOnly = Tool.Annotations(readOnlyHint: true)

    static func schema(_ properties: [String: Value], required: [String] = []) -> Value {
        var object: [String: Value] = ["type": "object", "properties": .object(properties), "additionalProperties": false]
        if !required.isEmpty { object["required"] = .array(required.map { .string($0) }) }
        return .object(object)
    }

    static func prop(_ type: String, _ description: String, enumValues: [String]? = nil, minimum: Int? = nil, maximum: Int? = nil) -> Value {
        var object: [String: Value] = ["type": .string(type), "description": .string(description)]
        if let enumValues { object["enum"] = .array(enumValues.map { .string($0) }) }
        if let minimum { object["minimum"] = .int(minimum) }
        if let maximum { object["maximum"] = .int(maximum) }
        return .object(object)
    }

    static let idProp = prop("integer", "Meeting id from list_meetings or search_meetings.")
    static let fromProp = prop("string", "Only meetings that started at or after this time (ISO 8601 or YYYY-MM-DD).")
    static let toProp = prop("string", "Only meetings that started before this time (ISO 8601 or YYYY-MM-DD).")

    static let definitions: [Tool] = [
        Tool(
            name: "list_meetings",
            title: "List meetings",
            description: "List meetings, newest first, with title, time, duration, attendees, folder and what's available (transcript, enhanced notes, recording). Filter by date range, folder, attendee, company, sentiment or open action items.",
            inputSchema: schema([
                "from": fromProp,
                "to": toProp,
                "folder": prop("string", "Folder name."),
                "attendee": prop("string", "Part of an attendee's name or email."),
                "company": prop("string", "Attendee email domain, e.g. acme.com."),
                "status": prop("string", "Meeting state.", enumValues: MeetingStatus.allCases.map(\.rawValue)),
                "sentiment_below": prop("number", "Only meetings with sentiment under this value (-1 to 1)."),
                "sentiment_above": prop("number", "Only meetings with sentiment over this value (-1 to 1)."),
                "has_open_action_items": prop("boolean", "Only meetings with (true) or without (false) open action items."),
                "limit": prop("integer", "Max results (default 20).", minimum: 1, maximum: 200),
                "offset": prop("integer", "Skip this many results, for paging.", minimum: 0)
            ]),
            annotations: readOnly
        ),
        Tool(
            name: "get_meeting",
            title: "Get meeting",
            description: "One meeting's details: attendees, the user's raw notes, the AI-enhanced notes, template, insights (talk time, sentiment, action items, topics) and where it was shared. Doesn't include the transcript; use get_transcript.",
            inputSchema: schema(["id": idProp], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "get_transcript",
            title: "Get transcript",
            description: "What was said in a meeting, as \"[mm:ss] Me: …\" / \"[mm:ss] Them: …\" lines (Me is the user's mic, Them is everyone else). Long transcripts come in pages: if the result has next_from_seconds, call again with from_seconds set to it.",
            inputSchema: schema([
                "id": idProp,
                "speaker": prop("string", "Only lines from this speaker.", enumValues: ["me", "them"]),
                "from_seconds": prop("number", "Start at this many seconds into the meeting."),
                "to_seconds": prop("number", "Stop at this many seconds into the meeting."),
                "format": prop("string", "text (default) or segments (JSON with start/end times).", enumValues: ["text", "segments"]),
                "max_chars": prop("integer", "Page size in characters (default 40000).", minimum: 200, maximum: 200_000)
            ], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "search_meetings",
            title: "Search meetings",
            description: "Search titles, notes and transcripts. Returns matching meetings with snippets and, for transcript hits, the time and speaker. mode=keyword matches words exactly; semantic matches meaning (on-device embeddings, macOS only); hybrid (default) does both.",
            inputSchema: schema([
                "query": prop("string", "What to look for."),
                "mode": prop("string", "Search mode.", enumValues: ["hybrid", "keyword", "semantic"]),
                "from": fromProp,
                "to": toProp,
                "limit": prop("integer", "Max meetings (default 10).", minimum: 1, maximum: 50)
            ], required: ["query"]),
            annotations: readOnly
        ),
        Tool(
            name: "get_recording",
            title: "Get recording",
            description: "Where a meeting's audio is on disk: file paths for the mic (the user) and system (everyone else) tracks, duration, format and size. Audio is never returned inline.",
            inputSchema: schema(["id": idProp], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "list_folders",
            title: "List folders",
            description: "The user's meeting folders with how many meetings each holds.",
            inputSchema: schema([:]),
            annotations: readOnly
        ),
        Tool(
            name: "list_people",
            title: "List people",
            description: "People the user has met with (from calendar attendees), most frequent first, with email, company domain, meeting count and when they last met.",
            inputSchema: schema([
                "query": prop("string", "Part of a name or email."),
                "limit": prop("integer", "Max results (default 50).", minimum: 1, maximum: 500)
            ]),
            annotations: readOnly
        ),
        Tool(
            name: "list_companies",
            title: "List companies",
            description: "Companies (attendee email domains, personal email providers excluded) the user has met with, with people and meeting counts.",
            inputSchema: schema(["limit": prop("integer", "Max results (default 50).", minimum: 1, maximum: 500)]),
            annotations: readOnly
        ),
        Tool(
            name: "get_insights",
            title: "Get insights",
            description: "A meeting's analysis: talk time for the user vs. others, sentiment (-1 to 1 with a label), action items with owners, and topics.",
            inputSchema: schema(["id": idProp], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "list_action_items",
            title: "List action items",
            description: "Action items across meetings, newest meetings first, with owner and the meeting they came from.",
            inputSchema: schema([
                "from": fromProp,
                "to": toProp,
                "owner": prop("string", "Part of the owner's name."),
                "include_done": prop("boolean", "Include completed items (default false)."),
                "limit": prop("integer", "Max meetings to scan (default 50).", minimum: 1, maximum: 200)
            ]),
            annotations: readOnly
        )
    ]

    // MARK: - Results

    /// snake_case JSON with ISO 8601 dates, the convention MCP tools use.
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return encoder
    }

    static func result<T: Encodable>(_ value: T, summary: String? = nil) throws -> CallTool.Result {
        let data = try encoder.encode(value)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let structured = try JSONDecoder().decode(Value.self, from: data)
        var content: [Tool.Content] = []
        if let summary { content.append(.text(text: summary, annotations: nil, _meta: nil)) }
        content.append(.text(text: json, annotations: nil, _meta: nil))
        return CallTool.Result(content: content, structuredContent: Optional(structured), isError: false)
    }

    /// MCP requires structured content to be a JSON object, so lists go under a key.
    static func result<T: Encodable>(_ key: String, _ items: [T], summary: String? = nil) throws -> CallTool.Result {
        try result([key: items], summary: summary)
    }

    // MARK: - list_meetings

    struct MeetingList: Encodable {
        let meetings: [MeetingSummary]
        let count: Int
        let nextOffset: Int?
        enum CodingKeys: String, CodingKey { case meetings, count, nextOffset = "next_offset" }
    }

    static func listMeetings(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        var filter = MeetingFilter(
            from: try args.date("from"),
            to: try args.date("to"),
            attendee: args.string("attendee"),
            companyDomain: args.string("company"),
            sentimentBelow: args.double("sentiment_below"),
            sentimentAbove: args.double("sentiment_above"),
            hasOpenActionItems: args.bool("has_open_action_items"),
            limit: min(200, max(1, args.int("limit") ?? 20)),
            offset: max(0, args.int("offset") ?? 0)
        )
        if let status = args.string("status") {
            guard let parsed = MeetingStatus(rawValue: status) else {
                throw OatError.invalidArgument("status must be one of \(MeetingStatus.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            filter.status = parsed
        }
        if let folderName = args.string("folder") {
            guard let folder = try FolderRepository(database: s.database).named(folderName) else {
                let names = try FolderRepository(database: s.database).all().map(\.name)
                throw OatError.notFound("folder \"\(folderName)\". Folders: \(names.isEmpty ? "none" : names.joined(separator: ", "))")
            }
            filter.folderId = folder.id
        }
        let meetings = try MeetingLibrary(database: s.database).list(filter)
        let next = meetings.count == filter.limit ? filter.offset + filter.limit : nil
        return try result(MeetingList(meetings: meetings, count: meetings.count, nextOffset: next))
    }

    // MARK: - get_meeting

    static func getMeeting(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let id = try s.meetingId(args)
        guard let detail = try MeetingLibrary(database: s.database).detail(id) else {
            throw OatError.notFound("meeting \(id)")
        }
        return try result(detail)
    }

    // MARK: - get_transcript

    struct TranscriptPage: Encodable {
        let meetingId: Int64
        let title: String
        let format: String
        let text: String?
        let segments: [DialogueLine]?
        let lineCount: Int
        let truncated: Bool
        let nextFromSeconds: Double?
        enum CodingKeys: String, CodingKey {
            case meetingId = "meeting_id", title, format, text, segments, lineCount = "line_count", truncated
            case nextFromSeconds = "next_from_seconds"
        }
    }

    static func getTranscript(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let id = try s.meetingId(args)
        guard let meeting = try MeetingRepository(database: s.database).find(id) else {
            throw OatError.notFound("meeting \(id)")
        }
        var segments = try TranscriptRepository(database: s.database).forMeeting(id)
        if let speaker = args.string("speaker") { segments = segments.filter { $0.speaker == speaker } }
        if let from = args.double("from_seconds") { segments = segments.filter { $0.endTime > from } }
        if let to = args.double("to_seconds") { segments = segments.filter { $0.startTime < to } }
        let format = args.string("format") ?? "text"
        let maxChars = min(200_000, max(200, args.int("max_chars") ?? 40_000))

        let lines = TranscriptFormatter.lines(segments)
        var used = 0
        var page: [DialogueLine] = []
        for line in lines {
            let cost = line.text.count + 20
            if used + cost > maxChars, !page.isEmpty { break }
            page.append(line)
            used += cost
        }
        let truncated = page.count < lines.count
        let next = truncated ? lines[page.count].start : nil
        if segments.isEmpty {
            let note = meeting.meetingStatus == .recording || meeting.meetingStatus == .processing
                ? "No transcript yet: the meeting is still \(meeting.status)."
                : "This meeting has no transcript."
            return try result(TranscriptPage(meetingId: id, title: meeting.title, format: format, text: format == "text" ? "" : nil,
                                             segments: format == "segments" ? [] : nil, lineCount: 0, truncated: false,
                                             nextFromSeconds: nil), summary: note)
        }
        if format == "segments" {
            return try result(TranscriptPage(meetingId: id, title: meeting.title, format: format, text: nil, segments: page,
                                             lineCount: page.count, truncated: truncated, nextFromSeconds: next))
        }
        let text = page.map { "[\(TranscriptFormatter.timestamp($0.start))] \(Speaker.displayName($0.speaker)): \($0.text)" }
            .joined(separator: "\n")
        // Plain text first so models read it naturally; metadata after.
        let data = try encoder.encode(TranscriptPage(
            meetingId: id, title: meeting.title, format: format, text: text, segments: nil,
            lineCount: page.count, truncated: truncated, nextFromSeconds: next))
        var content: [Tool.Content] = [.text(text: "# \(meeting.title)\n\n" + text, annotations: nil, _meta: nil)]
        if truncated {
            content.append(.text(text: "(Transcript continues. Call get_transcript again with from_seconds=\(next!).)", annotations: nil, _meta: nil))
        }
        let structured = try JSONDecoder().decode(Value.self, from: data)
        return CallTool.Result(content: content, structuredContent: Optional(structured), isError: false)
    }

    // MARK: - search_meetings

    struct SearchHit: Encodable {
        let meetingId: Int64
        let title: String
        let startedAt: Date
        let matches: [Match]
        let score: Double
        struct Match: Encodable {
            let source: String
            let snippet: String
            let atSeconds: Double?
            let speaker: String?
            enum CodingKeys: String, CodingKey { case source, snippet, atSeconds = "at_seconds", speaker }
        }
        enum CodingKeys: String, CodingKey { case meetingId = "meeting_id", title, startedAt = "started_at", matches, score }
    }

    struct SearchResults: Encodable {
        let query: String
        let mode: String
        let semanticAvailable: Bool
        let results: [SearchHit]
        enum CodingKeys: String, CodingKey { case query, mode, semanticAvailable = "semantic_available", results }
    }

    static func searchMeetings(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        guard let query = args.string("query")?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            throw OatError.invalidArgument("query is required.")
        }
        let mode = args.string("mode") ?? "hybrid"
        guard ["hybrid", "keyword", "semantic"].contains(mode) else {
            throw OatError.invalidArgument("mode must be hybrid, keyword or semantic.")
        }
        let limit = min(50, max(1, args.int("limit") ?? 10))
        let from = try args.date("from")
        let to = try args.date("to")

        var scores: [Int64: Double] = [:]
        var matches: [Int64: [SearchHit.Match]] = [:]
        if mode != "semantic" {
            for hit in try SearchRepository(database: s.database).hits(query, limit: 200) {
                // bm25 is negative-is-better; turn it into a positive score.
                scores[hit.meetingId, default: 0] += 1 + min(10, -hit.rank)
                if (matches[hit.meetingId]?.count ?? 0) < 5 {
                    matches[hit.meetingId, default: []].append(.init(source: hit.source.rawValue, snippet: hit.snippet, atSeconds: hit.time, speaker: hit.speaker))
                }
            }
        }
        let semanticAvailable = !s.embedder.embed("test").isEmpty
        if mode != "keyword", semanticAvailable {
            let repo = SemanticSearchRepository(database: s.database, embedder: s.embedder)
            for match in try repo.search(query, topK: 50) where match.score > 0.3 {
                scores[match.meetingId, default: 0] += Double(match.score) * 5
                if (matches[match.meetingId]?.count ?? 0) < 5 {
                    let snippet = match.chunkText.count > 240 ? String(match.chunkText.prefix(240)) + "…" : match.chunkText
                    matches[match.meetingId, default: []].append(.init(source: "semantic", snippet: snippet, atSeconds: nil, speaker: nil))
                }
            }
        }
        if mode == "semantic" && !semanticAvailable {
            throw OatError.invalidArgument("Semantic search isn't available here (no on-device embedding model). Use mode=keyword.")
        }

        let meetingRepo = MeetingRepository(database: s.database)
        var hits: [SearchHit] = []
        for (id, score) in scores {
            guard let meeting = try meetingRepo.find(id) else { continue }
            if let from, meeting.startedAt < from { continue }
            if let to, meeting.startedAt >= to { continue }
            hits.append(SearchHit(meetingId: id, title: meeting.title, startedAt: meeting.startedAt,
                                  matches: matches[id] ?? [], score: (score * 100).rounded() / 100))
        }
        hits.sort { ($0.score, $0.startedAt) > ($1.score, $1.startedAt) }
        let results = SearchResults(query: query, mode: mode, semanticAvailable: semanticAvailable, results: Array(hits.prefix(limit)))
        return try result(results, summary: hits.isEmpty ? "No meetings matched \"\(query)\"." : nil)
    }

    // MARK: - get_recording

    struct RecordingInfo: Encodable {
        struct Track: Encodable {
            let speaker: String
            let path: String
            let exists: Bool
            let format: String
            let sizeBytes: Int64?
            enum CodingKeys: String, CodingKey { case speaker, path, exists, format, sizeBytes = "size_bytes" }
        }
        let meetingId: Int64
        let startedAt: Date
        let durationSeconds: Double?
        let compressed: Bool
        let tracks: [Track]
        enum CodingKeys: String, CodingKey {
            case meetingId = "meeting_id", startedAt = "started_at", durationSeconds = "duration_seconds", compressed, tracks
        }
    }

    static func getRecording(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let id = try s.meetingId(args)
        guard try MeetingRepository(database: s.database).find(id) != nil else { throw OatError.notFound("meeting \(id)") }
        guard let root = s.root else {
            throw OatError.invalidArgument("Recordings stay on the user's Mac and aren't available from this server.")
        }
        let recordings = try RecordingRepository(database: s.database).forMeeting(id)
        guard !recordings.isEmpty else {
            return try result("recordings", [RecordingInfo](), summary: "Meeting \(id) has no recording.")
        }
        let infos = recordings.map { rec -> RecordingInfo in
            var tracks: [RecordingInfo.Track] = []
            for (speaker, stored) in [(Speaker.me, rec.micPath), (Speaker.them, rec.systemPath)] {
                guard let stored else { continue }
                let url = OatPaths.resolveRecordingPath(stored, root: root)
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                tracks.append(.init(speaker: speaker, path: url.path, exists: attrs != nil,
                                    format: url.pathExtension.lowercased(),
                                    sizeBytes: (attrs?[.size] as? NSNumber)?.int64Value))
            }
            return RecordingInfo(meetingId: id, startedAt: rec.startedAt, durationSeconds: rec.duration,
                                 compressed: rec.compressed, tracks: tracks)
        }
        return try result("recordings", infos)
    }

    // MARK: - Folders, people, companies

    struct FolderInfo: Encodable {
        let id: Int64
        let name: String
        let meetingCount: Int
        enum CodingKeys: String, CodingKey { case id, name, meetingCount = "meeting_count" }
    }

    static func listFolders(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let folders = try s.database.dbWriter.read { db in
            try FolderInfo.rows(db)
        }
        return try result("folders", folders)
    }

    static func listPeople(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        try result("people", try MeetingLibrary(database: s.database).people(matching: args.string("query"), limit: min(500, max(1, args.int("limit") ?? 50))))
    }

    static func listCompanies(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        try result("companies", try MeetingLibrary(database: s.database).companies(limit: min(500, max(1, args.int("limit") ?? 50))))
    }

    // MARK: - Insights

    static func getInsights(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let id = try s.meetingId(args)
        guard try MeetingRepository(database: s.database).find(id) != nil else { throw OatError.notFound("meeting \(id)") }
        guard let insight = try InsightRepository(database: s.database).forMeeting(id) else {
            return try result([String: String](), summary: "No insights for meeting \(id) yet (they're computed after the meeting is processed).")
        }
        return try result(InsightSummary(insight))
    }

    struct ActionItemRow: Encodable {
        let text: String
        let owner: String?
        let done: Bool
        let meetingId: Int64
        let meetingTitle: String
        let meetingStartedAt: Date
        enum CodingKeys: String, CodingKey {
            case text, owner, done, meetingId = "meeting_id", meetingTitle = "meeting_title", meetingStartedAt = "meeting_started_at"
        }
    }

    static func listActionItems(_ s: OatMCPService, _ args: Arguments) throws -> CallTool.Result {
        let includeDone = args.bool("include_done") ?? false
        let owner = args.string("owner")?.lowercased()
        let meetings = try MeetingLibrary(database: s.database).list(MeetingFilter(
            from: try args.date("from"), to: try args.date("to"),
            limit: min(200, max(1, args.int("limit") ?? 50))
        ))
        let insights = InsightRepository(database: s.database)
        var rows: [ActionItemRow] = []
        for meeting in meetings {
            guard let insight = try insights.forMeeting(meeting.id) else { continue }
            for item in insight.actionItems where includeDone || !item.done {
                if let owner, !(item.owner?.lowercased().contains(owner) ?? false) { continue }
                rows.append(ActionItemRow(text: item.text, owner: item.owner, done: item.done, meetingId: meeting.id,
                                          meetingTitle: meeting.title, meetingStartedAt: meeting.startedAt))
            }
        }
        return try result("action_items", rows, summary: rows.isEmpty ? "No matching action items." : nil)
    }
}

import GRDB

extension OatTools.FolderInfo {
    static func rows(_ db: Database) throws -> [OatTools.FolderInfo] {
        try Row.fetchAll(db, sql: """
            SELECT f.id AS id, f.name AS name, COUNT(m.id) AS n
            FROM folder f LEFT JOIN meeting m ON m.folderId = f.id
            GROUP BY f.id ORDER BY f.name
            """).map { OatTools.FolderInfo(id: $0["id"], name: $0["name"], meetingCount: $0["n"]) }
    }
}
