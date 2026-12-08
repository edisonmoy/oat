import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Creates a Notion page for each meeting, either as a row in a database or
/// as a child of a page. Uses an internal-integration token
/// (notion.so/my-integrations); share the database or page with the
/// integration first.
public struct NotionOutput: OutputTarget {
    public let id = "notion"
    public let displayName = "Notion"
    public let token: String
    /// A database or page id (32 hex chars, dashes optional) or its URL.
    public let parent: String
    public let baseURL: URL
    public let session: URLSession

    public static let apiVersion = "2022-06-28"

    public init(token: String, parent: String,
                baseURL: URL = URL(string: "https://api.notion.com")!, session: URLSession = .shared) {
        self.token = token
        self.parent = parent
        self.baseURL = baseURL
        self.session = session
    }

    public func push(_ snapshot: MeetingSnapshot) async throws -> URL? {
        guard !token.isEmpty else { throw OutputError.notConfigured("Notion token") }
        guard let parentId = Self.extractId(parent) else { throw OutputError.notConfigured("Notion page or database") }

        let blocks = NotionBlocks.from(markdown: Self.bodyMarkdown(snapshot))
        var properties: [String: Any]
        var parentJSON: [String: Any]
        if let titleProperty = try await databaseTitleProperty(parentId) {
            parentJSON = ["database_id": parentId]
            properties = [titleProperty: ["title": NotionBlocks.richText(snapshot.title)]]
        } else {
            parentJSON = ["page_id": parentId]
            properties = ["title": ["title": NotionBlocks.richText(snapshot.title)]]
        }

        let first = Array(blocks.prefix(100))
        let body: [String: Any] = ["parent": parentJSON, "properties": properties, "children": first]
        let (data, _) = try await HTTP.send(
            try HTTP.jsonRequest(url: baseURL.appendingPathComponent("v1/pages"), body: body, headers: headers),
            session: session
        )
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pageId = json["id"] as? String else {
            throw OutputError.invalidResponse("no page id")
        }
        // Notion accepts at most 100 blocks per request: append the rest.
        var rest = Array(blocks.dropFirst(100))
        while !rest.isEmpty {
            let batch = Array(rest.prefix(100))
            rest.removeFirst(batch.count)
            _ = try await HTTP.send(
                try HTTP.jsonRequest(url: baseURL.appendingPathComponent("v1/blocks/\(pageId)/children"),
                                     method: "PATCH", body: ["children": batch], headers: headers),
                session: session
            )
        }
        return (json["url"] as? String).flatMap(URL.init(string:))
    }

    private var headers: [String: String] {
        ["Authorization": "Bearer \(token)", "Notion-Version": Self.apiVersion]
    }

    /// The name of the database's title column, or nil if `id` isn't a database.
    private func databaseTitleProperty(_ id: String) async throws -> String? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/databases/\(id)"))
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 || http.statusCode == 400 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw OutputError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let props = json["properties"] as? [String: Any] else { return nil }
        for (name, value) in props {
            if let prop = value as? [String: Any], prop["type"] as? String == "title" { return name }
        }
        return "Name"
    }

    /// Notes first, then the transcript in a toggle-free tail.
    static func bodyMarkdown(_ snapshot: MeetingSnapshot) -> String {
        var parts: [String] = []
        if !snapshot.attendees.isEmpty {
            parts.append("**Attendees:** " + snapshot.attendees.map(\.name).joined(separator: ", "))
        }
        if let enhanced = snapshot.enhancedNotes, !enhanced.isEmpty {
            parts.append(enhanced)
        }
        if !snapshot.rawNotes.isEmpty {
            parts.append("## My notes\n\n" + snapshot.rawNotes)
        }
        if !snapshot.transcript.isEmpty {
            let lines = TranscriptFormatter.lines(snapshot.transcriptRecords(meetingId: 0))
            parts.append("## Transcript\n\n" + lines.map {
                "**\(Speaker.displayName($0.speaker))** [\(TranscriptFormatter.timestamp($0.start))]: \($0.text)"
            }.joined(separator: "\n\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// Accepts a bare id, a dashed UUID or a notion.so URL ending in the id.
    public static func extractId(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? trimmed
        let hex = candidate.lowercased().filter { $0.isHexDigit }
        // The id is the last 32 hex characters (URLs put the title first).
        guard hex.count >= 32 else { return nil }
        let id = String(hex.suffix(32))
        let parts = [id.prefix(8), id.dropFirst(8).prefix(4), id.dropFirst(12).prefix(4),
                     id.dropFirst(16).prefix(4), id.dropFirst(20)]
        return parts.map(String.init).joined(separator: "-")
    }
}

/// Converts the Markdown Oat produces into Notion blocks.
public enum NotionBlocks {
    // A line-by-line Markdown scanner: one branch per block type.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    public static func from(markdown: String) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        var inCode = false
        var code: [String] = []
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(block("paragraph", text: paragraph.joined(separator: "\n")))
            paragraph.removeAll()
        }

        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("```") {
                if inCode {
                    let text = richText(code.joined(separator: "\n"), parseBold: false)
                    blocks.append(["object": "block", "type": "code",
                                   "code": ["rich_text": text, "language": "plain text"]])
                    code.removeAll()
                } else {
                    flushParagraph()
                }
                inCode.toggle()
                continue
            }
            if inCode { code.append(line); continue }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { flushParagraph(); continue }

            if let (level, text) = heading(trimmed) {
                flushParagraph()
                blocks.append(block("heading_\(level)", text: text))
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                flushParagraph()
                var todo = block("to_do", text: String(trimmed.dropFirst(6)))
                if var inner = todo["to_do"] as? [String: Any] {
                    inner["checked"] = !trimmed.hasPrefix("- [ ] ")
                    todo["to_do"] = inner
                }
                blocks.append(todo)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                blocks.append(block("bulleted_list_item", text: String(trimmed.dropFirst(2))))
            } else if let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty,
                      trimmed[trimmed.index(after: dot)...].hasPrefix(" ") {
                flushParagraph()
                blocks.append(block("numbered_list_item", text: String(trimmed[trimmed.index(dot, offsetBy: 2)...])))
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                blocks.append(block("quote", text: String(trimmed.dropFirst(2))))
            } else if trimmed == "---" {
                flushParagraph()
                blocks.append(["object": "block", "type": "divider", "divider": [String: Any]()])
            } else {
                paragraph.append(trimmed)
            }
        }
        flushParagraph()
        if inCode, !code.isEmpty {
            blocks.append(block("paragraph", text: code.joined(separator: "\n")))
        }
        return blocks
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes >= 1, line.dropFirst(hashes).first == " " else { return nil }
        return (min(hashes, 3), String(line.dropFirst(hashes + 1)))
    }

    private static func block(_ type: String, text: String) -> [String: Any] {
        ["object": "block", "type": type, type: ["rich_text": richText(text)]]
    }

    /// Notion caps each text object at 2000 characters; `**bold**` becomes bold.
    public static func richText(_ text: String, parseBold: Bool = true) -> [[String: Any]] {
        var pieces: [(String, Bool)] = []
        if parseBold {
            let parts = text.components(separatedBy: "**")
            for (i, part) in parts.enumerated() where !part.isEmpty {
                // Odd indexes sit between a pair of ** markers.
                pieces.append((part, i % 2 == 1 && i < parts.count - (parts.count % 2 == 0 ? 1 : 0)))
            }
        } else {
            pieces = [(text, false)]
        }
        var result: [[String: Any]] = []
        for (piece, bold) in pieces {
            var rest = Substring(piece)
            while !rest.isEmpty {
                let chunk = rest.prefix(2000)
                rest = rest.dropFirst(chunk.count)
                var item: [String: Any] = ["type": "text", "text": ["content": String(chunk)]]
                if bold { item["annotations"] = ["bold": true] }
                result.append(item)
            }
        }
        return result
    }
}
