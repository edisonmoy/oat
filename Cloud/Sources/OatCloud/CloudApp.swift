import Foundation
import HTTPTypes
import Hummingbird
import MCP
import OatCore
import OatMCP

/// Settings for the cloud service, read from the environment.
public struct CloudConfig: Sendable {
    /// Bearer token for the API and MCP. Required.
    public var token: String
    /// Where the SQLite database lives.
    public var dataDirectory: URL
    /// Public base URL for share links, e.g. https://oat.example.com.
    public var publicURL: URL
    public var host: String
    public var port: Int

    public init(token: String, dataDirectory: URL, publicURL: URL, host: String = "0.0.0.0", port: Int = 8787) {
        self.token = token
        self.dataDirectory = dataDirectory
        self.publicURL = publicURL
        self.host = host
        self.port = port
    }

    /// `OAT_CLOUD_TOKEN` (required), `OAT_DATA` (default ./data), `PORT`
    /// (default 8787), `HOST`, `OAT_PUBLIC_URL` (default http://localhost:PORT).
    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) throws -> CloudConfig {
        guard let token = env["OAT_CLOUD_TOKEN"], token.count >= 16 else {
            throw OatError.invalidArgument("Set OAT_CLOUD_TOKEN to a random secret of at least 16 characters.")
        }
        let port = env["PORT"].flatMap(Int.init) ?? 8787
        let data = URL(fileURLWithPath: env["OAT_DATA"] ?? "data", isDirectory: true)
        let publicURL = env["OAT_PUBLIC_URL"].flatMap(URL.init(string:)) ?? URL(string: "http://localhost:\(port)")!
        return CloudConfig(token: token, dataDirectory: data, publicURL: publicURL, host: env["HOST"] ?? "0.0.0.0", port: port)
    }
}

/// Builds the HTTP application. Separate from `main` so tests can drive it.
public struct CloudApp: Sendable {
    public let config: CloudConfig
    public let database: AppDatabase
    public let shares: ShareStore
    let mcp: StatelessHTTPServerTransport

    /// Uploaded meetings can carry long transcripts.
    static let maxBody = 32 * 1024 * 1024

    public init(config: CloudConfig) async throws {
        self.config = config
        database = try AppDatabase.openShared(at: config.dataDirectory.appendingPathComponent(OatPaths.databaseFileName))
        shares = try ShareStore(database: database)
        // The bearer token is checked before a request reaches MCP, and agents
        // aren't browsers, so origin checks (a localhost DNS-rebinding guard) don't apply.
        mcp = StatelessHTTPServerTransport(validationPipeline: StandardValidationPipeline(validators: [
            AcceptHeaderValidator(mode: .jsonOnly),
            ContentTypeValidator(),
            ProtocolVersionValidator()
        ]))
        // Recordings stay on the user's Mac, so there's no recordings root.
        let server = await OatMCPService(database: database, root: nil).makeServer()
        try await server.start(transport: mcp)
    }

    public func router() -> Router<BasicRequestContext> {
        let router = Router()
        router.get("/health") { _, _ in "ok" }
        router.get("/s/:token") { _, context in try sharePage(context) }

        let api = router.group().add(middleware: BearerAuth(token: config.token))
        api.put("/v1/meetings/:uid") { request, context in try await upsert(request, context) }
        api.delete("/v1/meetings/:uid") { _, context in try delete(context) }
        api.post("/v1/meetings/:uid/share") { _, context in try share(context) }
        api.delete("/v1/meetings/:uid/share") { _, context in try unshare(context) }
        api.post("/mcp") { request, _ in try await handleMCP(request) }
        api.get("/mcp") { request, _ in try await handleMCP(request) }
        api.delete("/mcp") { request, _ in try await handleMCP(request) }
        return router
    }

    public func application() -> some ApplicationProtocol {
        Application(router: router(), configuration: .init(address: .hostname(config.host, port: config.port),
                                                           serverName: "oat-cloud"))
    }

    // MARK: - Meetings

    func upsert(_ request: Request, _ context: BasicRequestContext) async throws -> Response {
        let uid = try context.parameters.require("uid")
        let body = try await request.body.collect(upTo: Self.maxBody)
        let snapshot: MeetingSnapshot
        do {
            snapshot = try MeetingSnapshot.decoder.decode(MeetingSnapshot.self, from: Data(body.readableBytesView))
        } catch {
            throw HTTPError(.badRequest, message: "Body isn't a meeting: \(error)")
        }
        guard snapshot.uid == uid else { throw HTTPError(.badRequest, message: "uid in the path and body differ.") }
        let id = try snapshot.upsert(into: database)
        return try json(["uid": uid, "id": String(id)])
    }

    func delete(_ context: BasicRequestContext) throws -> Response {
        let uid = try context.parameters.require("uid")
        let meetings = MeetingRepository(database: database)
        if let id = try meetings.find(uid: uid)?.id { try meetings.delete(id) }
        try shares.unshare(uid: uid)
        return Response(status: .noContent)
    }

    // MARK: - Sharing

    func share(_ context: BasicRequestContext) throws -> Response {
        let uid = try context.parameters.require("uid")
        guard try MeetingRepository(database: database).find(uid: uid) != nil else {
            throw HTTPError(.notFound, message: "Upload the meeting before sharing it.")
        }
        let token = try shares.share(uid: uid)
        let url = config.publicURL.appendingPathComponent("s").appendingPathComponent(token)
        return try json(["url": url.absoluteString])
    }

    func unshare(_ context: BasicRequestContext) throws -> Response {
        try shares.unshare(uid: try context.parameters.require("uid"))
        return Response(status: .noContent)
    }

    func sharePage(_ context: BasicRequestContext) throws -> Response {
        let token = try context.parameters.require("token")
        guard let uid = try shares.uid(forToken: token),
              let id = try MeetingRepository(database: database).find(uid: uid)?.id else {
            throw HTTPError(.notFound, message: "This link doesn't exist or was turned off.")
        }
        let snapshot = try MeetingSnapshot.load(meetingId: id, from: database)
        return Response(status: .ok,
                        headers: [.contentType: "text/html; charset=utf-8", .cacheControl: "no-store"],
                        body: .init(byteBuffer: ByteBuffer(string: SharePage.html(snapshot))))
    }

    // MARK: - MCP

    func handleMCP(_ request: Request) async throws -> Response {
        let body = try await request.body.collect(upTo: 4 * 1024 * 1024)
        var headers: [String: String] = [:]
        for field in request.headers { headers[field.name.canonicalName] = field.value }
        let mcpRequest = MCP.HTTPRequest(method: request.method.rawValue, headers: headers,
                                         body: body.readableBytes > 0 ? Data(body.readableBytesView) : nil,
                                         path: request.uri.path)
        let reply = await mcp.handleRequest(mcpRequest)
        var fields = HTTPFields()
        for (name, value) in reply.headers {
            if let key = HTTPField.Name(name) { fields[key] = value }
        }
        let status = HTTPResponse.Status(code: reply.statusCode)
        guard let data = reply.bodyData else { return Response(status: status, headers: fields) }
        return Response(status: status, headers: fields, body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }

    // MARK: - Helpers

    func json(_ object: [String: String]) throws -> Response {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return Response(status: .ok, headers: [.contentType: "application/json"],
                        body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }
}

/// Requires `Authorization: Bearer <token>`, compared in constant time.
struct BearerAuth<Context: Hummingbird.RequestContext>: RouterMiddleware {
    let token: String

    func handle(_ request: Request, context: Context,
                next: (Request, Context) async throws -> Response) async throws -> Response {
        let header = request.headers[.authorization] ?? ""
        guard header.hasPrefix("Bearer "), Self.equal(String(header.dropFirst(7)), token) else {
            throw HTTPError(.unauthorized, headers: [.wwwAuthenticate: "Bearer"], message: "Missing or wrong bearer token.")
        }
        return try await next(request, context)
    }

    static func equal(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8)
        let y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
