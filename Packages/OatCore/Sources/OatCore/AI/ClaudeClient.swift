import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small client for the Anthropic Messages API, used for note enhancement,
/// Ask AI and recipes. Swift has no official Anthropic SDK, so this speaks
/// raw HTTP. Only text (notes and transcripts) is sent, never audio.
public struct ClaudeClient: Sendable {
    public static let defaultModel = "claude-opus-5-5"
    public static let apiVersion = "2026-10-21"
    /// Server-side fallback: if a safety classifier declines a request, the API
    /// retries it on a suitable model instead of returning a refusal.
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public struct Message: Sendable, Equatable {
        public var role: String
        public var content: String
        public init(role: String, content: String) {
            self.role = role
            self.content = content
        }
    }

    public var apiKey: String
    public var model: String
    /// Thinking depth and token spend: low, medium, high, xhigh, max.
    public var effort: String
    public var baseURL: URL
    public var session: URLSession

    public init(apiKey: String, model: String = ClaudeClient.defaultModel, effort: String = "medium",
                baseURL: URL = URL(string: "https://api.anthropic.com")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.effort = effort
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - Requests

    func request(system: String, messages: [Message], maxTokens: Int, stream: Bool) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw NoteEngineError.missingAPIKey }
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "output_config": ["effort": effort],
            "fallbacks": "default"
        ]
        if stream { body["stream"] = true }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// One request, whole reply. Returns the text blocks joined.
    public func complete(system: String, messages: [Message], maxTokens: Int = 16_000) async throws -> String {
        let urlRequest = try request(system: system, messages: messages, maxTokens: maxTokens, stream: false)
        let (data, response) = try await session.data(for: urlRequest)
        try Self.check(response, body: data)
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if reply.stopReason == "refusal" { throw NoteEngineError.refused(reply.stopDetails?.explanation) }
        return reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
    }

    /// Streams text as it's written.
    public func stream(system: String, messages: [Message],
                       maxTokens: Int = 16_000) async throws -> AsyncThrowingStream<String, Error> {
        let request = try request(system: system, messages: messages, maxTokens: maxTokens, stream: true)
        #if canImport(FoundationNetworking)
        // Linux Foundation has no incremental bytes API: read the whole body,
        // then replay it through the same parser.
        let (data, response) = try await session.data(for: request)
        try Self.check(response, body: data)
        let lines = (String(bytes: data, encoding: .utf8) ?? "").components(separatedBy: "\n")
        return Self.events(from: AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        })
        #else
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            try Self.check(response, body: body)
        }
        try Self.check(response, body: Data())
        let lines = bytes.lines
        return Self.events(from: AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        })
        #endif
    }

    static func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw NoteEngineError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw NoteEngineError.api(status: http.statusCode, message: errorMessage(from: body))
        }
    }

    /// SSE lines in, text out.
    static func events(from lines: AsyncThrowingStream<String, Error>) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var parser = SSEParser()
                    for try await line in lines {
                        for event in parser.feed(line: line) { try emit(event, to: continuation) }
                    }
                    for event in parser.finish() { try emit(event, to: continuation) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func emit(_ event: SSEParser.Event, to continuation: AsyncThrowingStream<String, Error>.Continuation) throws {
        switch event {
        case .text(let text): continuation.yield(text)
        case .refusal(let why): throw NoteEngineError.refused(why)
        case .error(let message): throw NoteEngineError.api(status: 200, message: message)
        }
    }

    // MARK: - Parsing

    struct Reply: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        struct StopDetails: Decodable {
            let explanation: String?
        }
        let content: [Block]
        let stopReason: String?
        let stopDetails: StopDetails?
        enum CodingKeys: String, CodingKey {
            case content, stopReason = "stop_reason", stopDetails = "stop_details"
        }
    }

    static func errorMessage(from data: Data) -> String {
        struct APIError: Decodable {
            struct Detail: Decodable { let message: String }
            let error: Detail
        }
        if let parsed = try? JSONDecoder().decode(APIError.self, from: data) { return parsed.error.message }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Turns `data:` lines of the Messages SSE stream into text and stop events.
    /// Thinking deltas and bookkeeping events are ignored.
    struct SSEParser {
        enum Event: Equatable {
            case text(String)
            case refusal(String?)
            case error(String)
        }

        private var data: [String] = []

        mutating func feed(line: String) -> [Event] {
            if line.isEmpty { return flush() }
            if line.hasPrefix("data:") {
                data.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                // URLSession's line reader drops blank separators, so treat each
                // complete JSON payload as its own event.
                if let event = data.last, event.hasPrefix("{"),
                   (try? JSONSerialization.jsonObject(with: Data(event.utf8))) != nil {
                    return flush()
                }
            }
            return []
        }

        mutating func finish() -> [Event] { flush() }

        private mutating func flush() -> [Event] {
            defer { data.removeAll() }
            guard !data.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: Data(data.joined(separator: "\n").utf8)) as? [String: Any],
                  let type = object["type"] as? String else { return [] }
            switch type {
            case "content_block_delta":
                guard let delta = object["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                      let text = delta["text"] as? String else { return [] }
                return [.text(text)]
            case "message_delta":
                guard let delta = object["delta"] as? [String: Any],
                      delta["stop_reason"] as? String == "refusal" else { return [] }
                let details = delta["stop_details"] as? [String: Any] ?? object["stop_details"] as? [String: Any]
                return [.refusal(details?["explanation"] as? String)]
            case "error":
                let error = object["error"] as? [String: Any]
                return [.error(error?["message"] as? String ?? "Stream error")]
            default:
                return []
            }
        }
    }
}

/// Note enhancement with Claude.
public struct ClaudeEnhancer: NoteEnhancer {
    public var client: ClaudeClient

    public init(client: ClaudeClient) {
        self.client = client
    }

    public func enhance(rawNotes: String, transcript: String, template: Template?) async throws -> String {
        let prompt = NotePrompt.build(rawNotes: rawNotes, transcript: transcript, template: template)
        return try await client.complete(system: prompt.system, messages: [.init(role: "user", content: prompt.user)])
    }
}
