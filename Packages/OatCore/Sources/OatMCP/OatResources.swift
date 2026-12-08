import Foundation
import MCP
import OatCore

/// Meetings as attachable resources:
///   oat://meetings/{id}             notes + transcript as Markdown
///   oat://meetings/{id}/notes       notes only
///   oat://meetings/{id}/transcript  transcript only
enum OatResources {
    static let templates: [Resource.Template] = [
        Resource.Template(uriTemplate: "oat://meetings/{id}", name: "meeting",
                          title: "Meeting", description: "A meeting's notes and transcript as Markdown.",
                          mimeType: "text/markdown"),
        Resource.Template(uriTemplate: "oat://meetings/{id}/notes", name: "meeting-notes",
                          title: "Meeting notes", description: "Enhanced and raw notes.", mimeType: "text/markdown"),
        Resource.Template(uriTemplate: "oat://meetings/{id}/transcript", name: "meeting-transcript",
                          title: "Meeting transcript", description: "Me/Them transcript with timestamps.", mimeType: "text/plain")
    ]

    enum Part { case all, notes, transcript }

    static func parse(_ uri: String) -> (Int64, Part)? {
        let prefix = "oat://meetings/"
        guard uri.hasPrefix(prefix) else { return nil }
        let parts = uri.dropFirst(prefix.count).split(separator: "/").map(String.init)
        guard let first = parts.first, let id = Int64(first) else { return nil }
        switch parts.count {
        case 1: return (id, .all)
        case 2 where parts[1] == "notes": return (id, .notes)
        case 2 where parts[1] == "transcript": return (id, .transcript)
        default: return nil
        }
    }
}

extension OatMCPService {
    /// The 50 most recent meetings.
    func listResources() throws -> ListResources.Result {
        let meetings = try MeetingLibrary(database: database).list(MeetingFilter(limit: 50))
        let formatter = ISO8601DateFormatter()
        return ListResources.Result(resources: meetings.map { m in
            let with = m.attendees.isEmpty ? "" : " with " + m.attendees.map(\.name).joined(separator: ", ")
            return Resource(name: m.title, uri: "oat://meetings/\(m.id)",
                            description: "\(formatter.string(from: m.startedAt))\(with)",
                            mimeType: "text/markdown")
        })
    }

    func readResource(uri: String) throws -> ReadResource.Result {
        guard let (id, part) = OatResources.parse(uri) else {
            throw MCPError.invalidParams("Unknown resource \(uri). Use oat://meetings/{id}, …/notes or …/transcript.")
        }
        guard let meeting = try MeetingRepository(database: database).find(id) else {
            throw MCPError.invalidParams("No meeting \(id).")
        }
        let notes = NoteRepository(database: database)
        let raw = try notes.note(for: id, kind: .raw)?.contentMarkdown ?? ""
        let enhanced = try notes.enhancedNote(for: id)?.contentMarkdown
        let segments = try TranscriptRepository(database: database).forMeeting(id)
        let attendees = try AttendeeRepository(database: database).forMeeting(id)
        let text: String
        let mime: String
        switch part {
        case .all:
            text = MeetingMarkdown.render(meeting: meeting, attendees: attendees, rawNotes: raw,
                                          enhancedNotes: enhanced, segments: segments)
            mime = "text/markdown"
        case .notes:
            text = MeetingMarkdown.render(meeting: meeting, attendees: attendees, rawNotes: raw, enhancedNotes: enhanced,
                                          segments: [], includeTranscript: false)
            mime = "text/markdown"
        case .transcript:
            text = segments.isEmpty ? "(no transcript)" : TranscriptFormatter.text(segments)
            mime = "text/plain"
        }
        return ReadResource.Result(contents: [.text(text, uri: uri, mimeType: mime)])
    }
}

/// Ready-made prompts clients can offer as slash commands.
enum OatPrompts {
    static let definitions: [Prompt] = [
        Prompt(name: "summarize_meeting", title: "Summarize a meeting",
               description: "Summarize one meeting: decisions, action items with owners, open questions.",
               arguments: [Prompt.Argument(name: "id", description: "Meeting id", required: true)]),
        Prompt(name: "prep_for_meeting", title: "Prep for a meeting",
               description: "Brief me before talking to someone, from every past meeting with them.",
               arguments: [Prompt.Argument(name: "person", description: "Name or email", required: true)]),
        Prompt(name: "weekly_review", title: "Weekly review",
               description: "Review the last N days of meetings: themes, decisions, open action items.",
               arguments: [Prompt.Argument(name: "days", description: "How many days back (default 7)", required: false)])
    ]
}

extension OatMCPService {
    func prompt(name: String, arguments: [String: String]) throws -> GetPrompt.Result {
        switch name {
        case "summarize_meeting":
            guard let raw = arguments["id"], let id = Int64(raw) else {
                throw MCPError.invalidParams("summarize_meeting needs a numeric id.")
            }
            let content = try readResource(uri: "oat://meetings/\(id)").contents.first?.text ?? ""
            return GetPrompt.Result(description: "Summarize meeting \(id)", messages: [
                .user(.text(text: """
                Summarize this meeting in under 200 words. Lead with decisions, then action items \
                as "- owner: task", then open questions. Quote the transcript where it settles something.

                \(content)
                """))
            ])
        case "prep_for_meeting":
            guard let person = arguments["person"], !person.isEmpty else {
                throw MCPError.invalidParams("prep_for_meeting needs a person.")
            }
            let meetings = try MeetingLibrary(database: database).list(MeetingFilter(attendee: person, limit: 10))
            let iso = ISO8601DateFormatter()
            let list = meetings.map { "- id \($0.id): \($0.title) (\(iso.string(from: $0.startedAt)))" }
                .joined(separator: "\n")
            return GetPrompt.Result(description: "Prep for \(person)", messages: [
                .user(.text(text: """
                I'm about to meet \(person). Using Oat's get_meeting and get_transcript tools on the \
                meetings below, brief me: who they are, what we discussed, what I promised them, \
                what they promised me, and anything unresolved. Keep it to one screen.

                Past meetings with \(person):
                \(list.isEmpty ? "(none found: try list_people or search_meetings)" : list)
                """))
            ])
        case "weekly_review":
            let days = Int(arguments["days"] ?? "") ?? 7
            let since = Date().addingTimeInterval(-Double(days) * 86_400)
            let meetings = try MeetingLibrary(database: database).list(MeetingFilter(from: since, limit: 100))
            let list = meetings.map { "- id \($0.id): \($0.title)" }.joined(separator: "\n")
            return GetPrompt.Result(description: "Review of the last \(days) days", messages: [
                .user(.text(text: """
                Review my meetings from the last \(days) days using Oat's tools (get_meeting for notes, \
                list_action_items for follow-ups). Give me: recurring themes, key decisions, open \
                action items by owner, and anything that looks at risk.

                Meetings:
                \(list.isEmpty ? "(none)" : list)
                """))
            ])
        default:
            throw MCPError.invalidParams("Unknown prompt \(name).")
        }
    }
}
