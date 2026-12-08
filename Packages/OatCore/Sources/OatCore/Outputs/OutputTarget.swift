import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a finished meeting can be sent.
public protocol OutputTarget: Sendable {
    /// Stable id stored in `outputLog.target`, e.g. "notion".
    var id: String { get }
    var displayName: String { get }
    /// Sends the meeting and returns a link to where it landed, if there is one.
    func push(_ snapshot: MeetingSnapshot) async throws -> URL?
}

public enum OutputError: Error, LocalizedError, Equatable {
    case http(status: Int, body: String)
    case invalidResponse(String)
    case notConfigured(String)

    public var errorDescription: String? {
        switch self {
        case .http(let status, let body): return "HTTP \(status): \(body.prefix(300))"
        case .invalidResponse(let detail): return "Unexpected response: \(detail)"
        case .notConfigured(let what): return "\(what) isn't set up."
        }
    }
}

/// Sends a meeting to several targets and records each result in `outputLog`.
public struct OutputDispatcher: Sendable {
    public let targets: [any OutputTarget]
    public let log: OutputLogRepository

    public init(targets: [any OutputTarget], log: OutputLogRepository) {
        self.targets = targets
        self.log = log
    }

    /// Pushes to every target; one failing doesn't stop the others.
    @discardableResult
    public func push(meetingId: Int64, snapshot: MeetingSnapshot) async -> [OutputLog] {
        var results: [OutputLog] = []
        for target in targets {
            let entry: OutputLog
            do {
                let url = try await target.push(snapshot)
                entry = OutputLog(meetingId: meetingId, target: target.id, status: .ok, url: url?.absoluteString)
            } catch {
                entry = OutputLog(meetingId: meetingId, target: target.id, status: .failed, detail: error.localizedDescription)
            }
            results.append((try? log.record(entry)) ?? entry)
        }
        return results
    }
}

// MARK: - HTTP helper

enum HTTP {
    static func send(
        _ request: URLRequest,
        session: URLSession
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OutputError.invalidResponse("not HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OutputError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return (data, http)
    }

    static func jsonRequest(url: URL, method: String = "POST", body: Any, headers: [String: String] = [:]) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 30
        return request
    }
}

// MARK: - Markdown folder

/// Writes `<yyyy-MM-dd> <title>.md` into a folder (e.g. an Obsidian vault).
/// Re-pushing a meeting overwrites its file rather than adding another.
public struct MarkdownFolderOutput: OutputTarget {
    public let id = "markdown"
    public let displayName = "Markdown folder"
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func push(_ snapshot: MeetingSnapshot) async throws -> URL? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName(for: snapshot))
        let attendeeList = snapshot.attendees
            .map { "\"\($0.name.replacingOccurrences(of: "\"", with: "'"))\"" }
            .joined(separator: ", ")
        let frontMatter = """
        ---
        oat_uid: \(snapshot.uid)
        date: \(ISO8601DateFormatter().string(from: snapshot.startedAt))
        attendees: [\(attendeeList)]
        ---

        """
        // Remove an earlier file for this meeting whose title has since changed.
        if let existing = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in existing where file.pathExtension == "md" && file.lastPathComponent != url.lastPathComponent {
                if let head = try? String(contentsOf: file, encoding: .utf8).prefix(200),
                   head.contains("oat_uid: \(snapshot.uid)") {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
        try (frontMatter + snapshot.markdown).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func fileName(for snapshot: MeetingSnapshot) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let unsafe = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let title = snapshot.title.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return "\(formatter.string(from: snapshot.startedAt)) \(title.prefix(120)).md"
    }
}

// MARK: - Slack

/// Posts a summary to a Slack channel through an incoming webhook.
public struct SlackWebhookOutput: OutputTarget {
    public let id = "slack"
    public let displayName = "Slack"
    public let webhookURL: URL
    public let session: URLSession

    public init(webhookURL: URL, session: URLSession = .shared) {
        self.webhookURL = webhookURL
        self.session = session
    }

    public func push(_ snapshot: MeetingSnapshot) async throws -> URL? {
        let body: [String: Any] = ["text": Self.message(for: snapshot)]
        let request = try HTTP.jsonRequest(url: webhookURL, body: body)
        _ = try await HTTP.send(request, session: session)
        return nil
    }

    /// Slack "mrkdwn": *bold*, bullet lines, no headings.
    static func message(for snapshot: MeetingSnapshot) -> String {
        var lines = ["*\(snapshot.title)*"]
        if !snapshot.attendees.isEmpty {
            lines.append("_With " + snapshot.attendees.map(\.name).joined(separator: ", ") + "_")
        }
        let notes = (snapshot.enhancedNotes?.isEmpty == false ? snapshot.enhancedNotes! : snapshot.rawNotes)
        lines.append(toSlack(notes))
        var text = lines.filter { !$0.isEmpty }.joined(separator: "\n")
        if text.count > 3500 { text = String(text.prefix(3500)) + "\n…" }
        return text
    }

    static func toSlack(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).map { raw -> String in
            var line = String(raw)
            if line.hasPrefix("#") {
                let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                return "*\(heading)*"
            }
            line = line.replacingOccurrences(of: "**", with: "*")
            if line.hasPrefix("- [ ] ") { return "☐ " + line.dropFirst(6) }
            if line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") { return "☑ " + line.dropFirst(6) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { return "• " + line.dropFirst(2) }
            return line
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Generic webhook (Zapier, Make, n8n, your own server)

/// POSTs the whole `MeetingSnapshot` as JSON. Add a bearer token to
/// authenticate to your endpoint.
public struct WebhookOutput: OutputTarget {
    public let id = "webhook"
    public let displayName = "Webhook"
    public let url: URL
    public let bearerToken: String?
    public let session: URLSession

    public init(url: URL, bearerToken: String? = nil, session: URLSession = .shared) {
        self.url = url
        self.bearerToken = bearerToken
        self.session = session
    }

    public func push(_ snapshot: MeetingSnapshot) async throws -> URL? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("meeting.ready", forHTTPHeaderField: "X-Oat-Event")
        request.setValue("oat-meeting.v1", forHTTPHeaderField: "X-Oat-Schema")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        struct Payload: Encodable {
            let event = "meeting.ready"
            let meeting: MeetingSnapshot
            let markdown: String
        }
        request.httpBody = try MeetingSnapshot.encoder.encode(Payload(meeting: snapshot, markdown: snapshot.markdown))
        request.timeoutInterval = 30
        _ = try await HTTP.send(request, session: session)
        return nil
    }
}
