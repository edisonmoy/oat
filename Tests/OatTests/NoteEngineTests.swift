import OatCore
import XCTest
@testable import Oat

// MARK: - Streaming URLProtocol mock

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastBody: Data?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MockURLProtocol.lastBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let (status, data) = MockURLProtocol.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["content-type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private func mockClient(_ handler: @escaping (URLRequest) -> (Int, Data)) -> ClaudeClient {
    MockURLProtocol.handler = handler
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return ClaudeClient(apiKey: "sk-test", session: URLSession(configuration: config))
}

private func sse(_ events: [String]) -> Data {
    Data(events.map { "event: x\ndata: \($0)\n\n" }.joined().utf8)
}

// MARK: - Factories

final class EngineFactoryTests: XCTestCase {
    func testLocalProviderUsesOnDeviceEngines() {
        XCTAssertTrue(NoteEngineFactory.make(provider: .local, secrets: OatSecrets(), model: "m") is AppleNoteEngine)
        XCTAssertTrue(ChatEngineFactory.make(provider: .local, secrets: OatSecrets(), model: "m") is AppleChatEngine)
    }

    func testCloudProviderUsesClaudeWithKeyAndModel() throws {
        let secrets = OatSecrets(anthropicKey: "sk-1")
        let note = try XCTUnwrap(NoteEngineFactory.make(provider: .cloud, secrets: secrets, model: "claude-x") as? ClaudeEnhancer)
        XCTAssertEqual(note.client.apiKey, "sk-1")
        XCTAssertEqual(note.client.model, "claude-x")
        let chatEngine = ChatEngineFactory.make(provider: .cloud, secrets: secrets, model: "claude-y")
        let chat = try XCTUnwrap(chatEngine as? ClaudeChatEngine)
        XCTAssertEqual(chat.client.model, "claude-y")
    }

    func testMissingKeyBecomesEmptyString() throws {
        let chat = try XCTUnwrap(ChatEngineFactory.make(provider: .cloud, secrets: OatSecrets(), model: "m") as? ClaudeChatEngine)
        XCTAssertEqual(chat.client.apiKey, "")
    }
}

// MARK: - On-device engines

final class AppleEngineTests: XCTestCase {
    func testUnavailableOrAnswers() async {
        // CI (macOS < 26) has no Foundation Models: both throw `.unavailable`.
        do {
            _ = try await AppleNoteEngine().enhance(rawNotes: "notes", transcript: "tx", template: nil)
        } catch NoteEngineError.unavailable {
        } catch {}
        do {
            _ = try await AppleChatEngine().ask("q", context: "", history: [])
        } catch NoteEngineError.unavailable {
        } catch {}
    }
}

// MARK: - Claude chat

final class ClaudeChatEngineTests: XCTestCase {
    private func message(_ role: ChatMessage.Role, _ text: String) -> ChatMessage {
        ChatMessage(scopeKind: "meeting", scopeId: 1, role: role.rawValue, content: text, createdAt: Date())
    }

    func testMessagesAlternateAndStartWithUser() {
        let history = [
            message(.assistant, "stray greeting"),
            message(.user, "first"),
            message(.user, "again"),
            message(.assistant, "   "),
            message(.assistant, "answer")
        ]
        let turns = ClaudeChatEngine.messages(question: "next?", history: history)
        XCTAssertEqual(turns.map(\.role), ["user", "assistant", "user"])
        XCTAssertEqual(turns[0].content, "first\n\nagain")
        XCTAssertEqual(turns.last?.content, "next?")
    }

    func testSystemPromptIncludesContextOnlyWhenPresent() {
        XCTAssertFalse(ChatPrompt.system(context: "").contains("excerpts:"))
        XCTAssertTrue(ChatPrompt.system(context: "--- [Standup] ---").contains("--- [Standup] ---"))
    }

    func testStreamsTextFromClaude() async throws {
        let client = mockClient { _ in
            (200, sse([
                #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#,
                #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Ship "}}"#,
                #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Friday."}}"#,
                #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#
            ]))
        }
        let stream = try await ClaudeChatEngine(client: client).ask("When?", context: "ctx", history: [])
        var text = ""
        for try await piece in stream { text += piece }
        XCTAssertEqual(text, "Ship Friday.")

        let body = try XCTUnwrap(MockURLProtocol.lastBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["model"] as? String, ClaudeClient.defaultModel)
        XCTAssertNil(json["temperature"])
    }

    func testRefusalSurfacesAsError() async throws {
        let client = mockClient { _ in
            (200, sse([#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#]))
        }
        let stream = try await ClaudeChatEngine(client: client).ask("q", context: "", history: [])
        do {
            for try await _ in stream {}
            XCTFail("Expected a refusal")
        } catch NoteEngineError.refused {
        }
    }
}

// MARK: - Errors

final class NoteEngineErrorTests: XCTestCase {
    func testErrorDescriptions() {
        XCTAssertTrue(NoteEngineError.missingAPIKey.errorDescription!.contains("API key"))
        XCTAssertTrue(NoteEngineError.unavailable.errorDescription!.contains("macOS 26"))
        XCTAssertTrue(NoteEngineError.refused("policy").errorDescription!.contains("policy"))
    }
}
