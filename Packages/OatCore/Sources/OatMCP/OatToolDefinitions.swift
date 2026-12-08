import Foundation
import MCP
import OatCore

extension OatTools {
    // MARK: - Definitions

    static let readOnly = Tool.Annotations(readOnlyHint: true)

    static func schema(_ properties: [String: Value], required: [String] = []) -> Value {
        var object: [String: Value] = [
            "type": "object", "properties": .object(properties), "additionalProperties": false
        ]
        if !required.isEmpty { object["required"] = .array(required.map { .string($0) }) }
        return .object(object)
    }

    static func prop(_ type: String, _ description: String, enumValues: [String]? = nil,
                     minimum: Int? = nil, maximum: Int? = nil) -> Value {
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
            description: "List meetings, newest first, with title, time, duration, attendees, folder and what's available "
                + "(transcript, enhanced notes, recording). Filter by date range, folder, attendee, company, sentiment "
                + "or open action items.",
            inputSchema: schema([
                "from": fromProp,
                "to": toProp,
                "folder": prop("string", "Folder name."),
                "attendee": prop("string", "Part of an attendee's name or email."),
                "company": prop("string", "Attendee email domain, e.g. acme.com."),
                "status": prop("string", "Meeting state.", enumValues: MeetingStatus.allCases.map(\.rawValue)),
                "sentiment_below": prop("number", "Only meetings with sentiment under this value (-1 to 1)."),
                "sentiment_above": prop("number", "Only meetings with sentiment over this value (-1 to 1)."),
                "has_open_action_items": prop("boolean",
                                              "Only meetings with (true) or without (false) open action items."),
                "limit": prop("integer", "Max results (default 20).", minimum: 1, maximum: 200),
                "offset": prop("integer", "Skip this many results, for paging.", minimum: 0)
            ]),
            annotations: readOnly
        ),
        Tool(
            name: "get_meeting",
            title: "Get meeting",
            description: "One meeting's details: attendees, the user's raw notes, the AI-enhanced notes, template, "
                + "insights (talk time, sentiment, action items, topics) and where it was shared. "
                + "Doesn't include the transcript; use get_transcript.",
            inputSchema: schema(["id": idProp], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "get_transcript",
            title: "Get transcript",
            description: "What was said in a meeting, as \"[mm:ss] Me: …\" / \"[mm:ss] Them: …\" lines "
                + "(Me is the user's mic, Them is everyone else). Long transcripts come in pages: if the result "
                + "has next_from_seconds, call again with from_seconds set to it.",
            inputSchema: schema([
                "id": idProp,
                "speaker": prop("string", "Only lines from this speaker.", enumValues: ["me", "them"]),
                "from_seconds": prop("number", "Start at this many seconds into the meeting."),
                "to_seconds": prop("number", "Stop at this many seconds into the meeting."),
                "format": prop("string", "text (default) or segments (JSON with start/end times).",
                               enumValues: ["text", "segments"]),
                "max_chars": prop("integer", "Page size in characters (default 40000).", minimum: 200, maximum: 200_000)
            ], required: ["id"]),
            annotations: readOnly
        ),
        Tool(
            name: "search_meetings",
            title: "Search meetings",
            description: "Search titles, notes and transcripts. Returns matching meetings with snippets and, for "
                + "transcript hits, the time and speaker. mode=keyword matches words exactly; semantic matches "
                + "meaning (on-device embeddings, macOS only); hybrid (default) does both.",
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
            description: "Where a meeting's audio is on disk: file paths for the mic (the user) and system "
                + "(everyone else) tracks, duration, format and size. Audio is never returned inline.",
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
            description: "People the user has met with (from calendar attendees), most frequent first, with email, "
                + "company domain, meeting count and when they last met.",
            inputSchema: schema([
                "query": prop("string", "Part of a name or email."),
                "limit": prop("integer", "Max results (default 50).", minimum: 1, maximum: 500)
            ]),
            annotations: readOnly
        ),
        Tool(
            name: "list_companies",
            title: "List companies",
            description: "Companies (attendee email domains, personal email providers excluded) the user has met "
                + "with, with people and meeting counts.",
            inputSchema: schema(["limit": prop("integer", "Max results (default 50).", minimum: 1, maximum: 500)]),
            annotations: readOnly
        ),
        Tool(
            name: "get_insights",
            title: "Get insights",
            description: "A meeting's analysis: talk time for the user vs. others, sentiment (-1 to 1 with a label), "
                + "action items with owners, and topics.",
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
}
