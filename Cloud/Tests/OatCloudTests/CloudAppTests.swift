import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdTesting
@testable import OatCloud
import OatCore
import XCTest

final class CloudAppTests: XCTestCase {
    let token = "test-token-0123456789"
    var dataDir: URL!

    override func setUp() async throws {
        dataDir = FileManager.default.temporaryDirectory.appendingPathComponent("oat-cloud-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dataDir)
    }

    func makeApp() async throws -> CloudApp {
        try await CloudApp(config: CloudConfig(token: token, dataDirectory: dataDir,
                                               publicURL: URL(string: "https://oat.example.com")!))
    }

    var auth: HTTPFields { [.authorization: "Bearer \(token)", .contentType: "application/json"] }

    /// A meeting as the Mac app sends it (MeetingSnapshot wire format).
    func snapshotJSON(uid: String = "uid-1") throws -> ByteBuffer {
        let json: [String: Any] = [
            "uid": uid, "title": "Pricing <review>",
            "startedAt": "2025-10-09T08:53:20Z", "endedAt": "2025-10-09T09:23:20Z",
            "folder": "Sales", "sourceApp": "Zoom",
            "attendees": [["name": "Dana Lee", "email": "dana@acme.com"]],
            "rawNotes": "- pricing",
            "enhancedNotes": "## Decisions\n- **Ship** annual plan\n- [ ] Me: send deck",
            "transcript": [
                ["speaker": "me", "start": 1, "end": 4, "text": "Let's ship the annual plan."],
                ["speaker": "them", "start": 5, "end": 8, "text": "Sounds good <script>"]
            ]
        ]
        return ByteBuffer(bytes: try JSONSerialization.data(withJSONObject: json))
    }

    func testHealthIsOpenEverythingElseNeedsTheToken() async throws {
        let app = try await makeApp()
        try await Application(router: app.router()).test(.router) { client in
            try await client.execute(uri: "/health", method: .get) { XCTAssertEqual($0.status, .ok) }
            try await client.execute(uri: "/v1/meetings/x", method: .put, body: try snapshotJSON()) {
                XCTAssertEqual($0.status, .unauthorized)
                XCTAssertEqual($0.headers[.wwwAuthenticate], "Bearer")
            }
            try await client.execute(uri: "/mcp", method: .post, headers: [.authorization: "Bearer wrong-token-0123456"]) {
                XCTAssertEqual($0.status, .unauthorized)
            }
        }
    }

    func testUploadShareViewUnshareDelete() async throws {
        let app = try await makeApp()
        try await Application(router: app.router()).test(.router) { client in
            // Upload twice: an update, not a duplicate.
            for _ in 0..<2 {
                try await client.execute(uri: "/v1/meetings/uid-1", method: .put, headers: auth, body: try snapshotJSON()) {
                    XCTAssertEqual($0.status, .ok)
                }
            }
            XCTAssertEqual(try MeetingRepository(database: app.database).all().count, 1)

            // Path and body must agree.
            try await client.execute(uri: "/v1/meetings/other", method: .put, headers: auth, body: try snapshotJSON()) {
                XCTAssertEqual($0.status, .badRequest)
            }
            try await client.execute(uri: "/v1/meetings/uid-1", method: .put, headers: auth, body: ByteBuffer(string: "nope")) {
                XCTAssertEqual($0.status, .badRequest)
            }

            // Share: same link both times, under the public URL.
            var link = ""
            for _ in 0..<2 {
                try await client.execute(uri: "/v1/meetings/uid-1/share", method: .post, headers: auth) { response in
                    XCTAssertEqual(response.status, .ok)
                    let json = try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: String]
                    let url = try XCTUnwrap(json?["url"])
                    XCTAssertTrue(url.hasPrefix("https://oat.example.com/s/"))
                    if !link.isEmpty { XCTAssertEqual(url, link) }
                    link = url
                }
            }
            let path = String(link.dropFirst("https://oat.example.com".count))

            // Public page: no token needed, HTML escaped, notes rendered.
            try await client.execute(uri: path, method: .get) { response in
                XCTAssertEqual(response.status, .ok)
                let html = String(buffer: response.body)
                XCTAssertTrue(html.contains("Pricing &lt;review&gt;"))
                XCTAssertTrue(html.contains("<b>Ship</b>"))
                XCTAssertTrue(html.contains("☐ Me: send deck"))
                XCTAssertTrue(html.contains("Sounds good &lt;script&gt;"))
                XCTAssertFalse(html.contains("<script>"))
            }

            // Unshare: the link stops working.
            try await client.execute(uri: "/v1/meetings/uid-1/share", method: .delete, headers: auth) {
                XCTAssertEqual($0.status, .noContent)
            }
            try await client.execute(uri: path, method: .get) { XCTAssertEqual($0.status, .notFound) }

            // Sharing a meeting that was never uploaded fails clearly.
            try await client.execute(uri: "/v1/meetings/missing/share", method: .post, headers: auth) {
                XCTAssertEqual($0.status, .notFound)
            }

            // Delete removes it.
            try await client.execute(uri: "/v1/meetings/uid-1", method: .delete, headers: auth) {
                XCTAssertEqual($0.status, .noContent)
            }
            XCTAssertEqual(try MeetingRepository(database: app.database).all().count, 0)
        }
    }

    func testMCPOverHTTP() async throws {
        let app = try await makeApp()
        let headers: HTTPFields = {
            var fields = auth
            fields[.accept] = "application/json, text/event-stream"
            return fields
        }()
        try await Application(router: app.router()).test(.router) { client in
            try await client.execute(uri: "/v1/meetings/uid-1", method: .put, headers: auth, body: try snapshotJSON()) {
                XCTAssertEqual($0.status, .ok)
            }
            let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#
            try await client.execute(uri: "/mcp", method: .post, headers: headers, body: ByteBuffer(string: initialize)) { response in
                XCTAssertEqual(response.status, .ok)
                XCTAssertTrue(String(buffer: response.body).contains(#""name":"oat""#))
            }
            let call: HTTPFields = {
                var fields = headers
                fields[HTTPField.Name("MCP-Protocol-Version")!] = "2025-06-18"
                return fields
            }()
            let list = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_meetings","arguments":{}}}"#
            try await client.execute(uri: "/mcp", method: .post, headers: call, body: ByteBuffer(string: list)) { response in
                XCTAssertEqual(response.status, .ok)
                XCTAssertTrue(String(buffer: response.body).contains("Pricing <review>"))
            }
            let recording = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_recording","arguments":{"id":1}}}"#
            try await client.execute(uri: "/mcp", method: .post, headers: call, body: ByteBuffer(string: recording)) { response in
                XCTAssertTrue(String(buffer: response.body).contains("stay on the user's Mac"))
            }
        }
    }

    func testConfigNeedsALongToken() {
        XCTAssertThrowsError(try CloudConfig.fromEnvironment([:]))
        XCTAssertThrowsError(try CloudConfig.fromEnvironment(["OAT_CLOUD_TOKEN": "short"]))
        let config = try? CloudConfig.fromEnvironment(["OAT_CLOUD_TOKEN": token, "PORT": "9000"])
        XCTAssertEqual(config?.port, 9000)
        XCTAssertEqual(config?.publicURL.absoluteString, "http://localhost:9000")
    }

    func testTokensAreUnguessableAndURLSafe() {
        let tokens = Set((0..<100).map { _ in ShareStore.newToken() })
        XCTAssertEqual(tokens.count, 100)
        XCTAssertTrue(tokens.allSatisfy { $0.count == 22 && !$0.contains("/") && !$0.contains("+") })
    }

    func testBearerComparison() {
        XCTAssertTrue(BearerAuth<BasicRequestContext>.equal("abc", "abc"))
        XCTAssertFalse(BearerAuth<BasicRequestContext>.equal("abc", "abd"))
        XCTAssertFalse(BearerAuth<BasicRequestContext>.equal("abc", "abcd"))
    }
}
