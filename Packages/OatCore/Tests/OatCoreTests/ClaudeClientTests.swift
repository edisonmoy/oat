import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import OatCore
import XCTest

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    nonisolated(unsafe) static var lastBody: Data?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else { return }
        // Bodies arrive as a stream in URLProtocol; read it back for assertions.
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            Self.lastBody = data
        } else {
            Self.lastBody = request.httpBody
        }
        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    static func session(_ handler: @escaping (URLRequest) throws -> (Int, Data)) -> URLSession {
        Self.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }
}

final class ClaudeClientTests: XCTestCase {
    var seen: URLRequest?

    func client(status: Int = 200, body: String) -> ClaudeClient {
        let session = MockURLProtocol.session { [unowned self] request in
            self.seen = request
            return (status, Data(body.utf8))
        }
        return ClaudeClient(apiKey: "sk-test", session: session)
    }

    func sentJSON() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(MockURLProtocol.lastBody)) as? [String: Any])
    }

    func testRequestUsesCurrentModelVersionAndFallbacks() async throws {
        let c = client(body: #"{"content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn"}"#)
        _ = try await c.complete(system: "sys", messages: [.init(role: "user", content: "hi")])
        XCTAssertEqual(seen?.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(seen?.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(seen?.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
        XCTAssertEqual(seen?.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        let body = try sentJSON()
        XCTAssertEqual(body["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(body["max_tokens"] as? Int, 16_000)
        XCTAssertEqual(body["fallbacks"] as? String, "default")
        XCTAssertEqual((body["output_config"] as? [String: String])?["effort"], "medium")
        XCTAssertEqual(body["system"] as? String, "sys")
        XCTAssertNil(body["temperature"], "sampling parameters are rejected on API version 2026-10-21")
        XCTAssertNil(body["thinking"], "thinking runs adaptive by default; disabling it is rejected")
        XCTAssertNil(body["stream"])
    }

    func testOnlyTextBlocksAreReturned() async throws {
        let c = client(body: #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"Clean"},{"type":"text","text":" notes"}],"stop_reason":"end_turn"}"#)
        let text = try await c.complete(system: "s", messages: [.init(role: "user", content: "x")])
        XCTAssertEqual(text, "Clean notes")
    }

    func testRefusalThrows() async {
        let c = client(body: #"{"content":[],"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber","explanation":"Not allowed"}}"#)
        do {
            _ = try await c.complete(system: "s", messages: [.init(role: "user", content: "x")])
            XCTFail("expected refusal")
        } catch NoteEngineError.refused(let why) {
            XCTAssertEqual(why, "Not allowed")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testAPIErrorMessageIsExtracted() async {
        let c = client(status: 429, body: #"{"type":"error","error":{"type":"rate_limit_error","message":"Slow down"}}"#)
        do {
            _ = try await c.complete(system: "s", messages: [.init(role: "user", content: "x")])
            XCTFail("expected error")
        } catch NoteEngineError.api(let status, let message) {
            XCTAssertEqual(status, 429)
            XCTAssertEqual(message, "Slow down")
            XCTAssertTrue(NoteEngineError.api(status: status, message: message).errorDescription!.contains("429"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testMissingKeyFailsBeforeAnyRequest() async {
        seen = nil
        var c = client(body: "{}")
        c.apiKey = ""
        do {
            _ = try await c.complete(system: "s", messages: [])
            XCTFail("expected missing key")
        } catch NoteEngineError.missingAPIKey {
            XCTAssertNil(seen)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    static let sse = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_1","type":"message","content":[]}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}

    event: content_block_start
    data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hello"}}

    event: ping
    data: {"type": "ping"}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":" world"}}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}

    event: message_stop
    data: {"type":"message_stop"}

    """

    func testStreamYieldsTextDeltasOnly() async throws {
        let c = client(body: Self.sse)
        var out = ""
        for try await piece in try await c.stream(system: "s", messages: [.init(role: "user", content: "x")]) { out += piece }
        XCTAssertEqual(out, "Hello world")
        XCTAssertEqual(try sentJSON()["stream"] as? Bool, true)
    }

    func testStreamRefusal() async throws {
        let body = """
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Part"}}

        data: {"type":"message_delta","delta":{"stop_reason":"refusal","stop_details":{"explanation":"Declined"}}}

        """
        let c = client(body: body)
        var out = ""
        do {
            for try await piece in try await c.stream(system: "s", messages: []) { out += piece }
            XCTFail("expected refusal")
        } catch NoteEngineError.refused(let why) {
            XCTAssertEqual(out, "Part")
            XCTAssertEqual(why, "Declined")
        }
    }

    func testStreamHTTPError() async {
        let c = client(status: 401, body: #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
        do {
            _ = try await c.stream(system: "s", messages: [])
            XCTFail("expected error")
        } catch NoteEngineError.api(let status, let message) {
            XCTAssertEqual(status, 401)
            XCTAssertEqual(message, "invalid x-api-key")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testSSEParserHandlesLinesWithoutBlankSeparators() {
        var parser = ClaudeClient.SSEParser()
        var events: [ClaudeClient.SSEParser.Event] = []
        for line in [
            "event: content_block_delta",
            #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"a"}}"#,
            #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"b"}}"#,
            #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        ] {
            events += parser.feed(line: line)
        }
        XCTAssertEqual(events, [.text("a"), .text("b"), .error("Overloaded")])
    }

    func testEnhancerUsesTemplatePrompt() async throws {
        let c = client(body: #"{"content":[{"type":"text","text":"Board notes"}],"stop_reason":"end_turn"}"#)
        let template = Template(name: "Board", systemPrompt: "BOARD PROMPT")
        let out = try await ClaudeEnhancer(client: c).enhance(rawNotes: "rough", transcript: "[00:01] Me: hi", template: template)
        XCTAssertEqual(out, "Board notes")
        let body = try sentJSON()
        XCTAssertEqual(body["system"] as? String, "BOARD PROMPT")
        let content = ((body["messages"] as? [[String: String]])?.first?["content"]) ?? ""
        XCTAssertTrue(content.contains("rough") && content.contains("Me: hi"))
    }
}
