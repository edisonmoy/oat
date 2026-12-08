import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Uploads meetings to an Oat cloud server, which powers share links and the
/// remote MCP endpoint for cloud agents.
///
/// Only text goes up (notes, transcript, attendees, insights); audio stays on
/// the Mac. Uploads are idempotent PUTs keyed by the meeting's `uid`.
///
/// Server API (see Cloud/README.md):
///   PUT    /v1/meetings/{uid}         body: MeetingSnapshot
///   DELETE /v1/meetings/{uid}
///   POST   /v1/meetings/{uid}/share   → {"url": "…"}
///   DELETE /v1/meetings/{uid}/share
public struct SyncClient: Sendable {
    public struct Report: Sendable {
        public var uploaded: Int
        public var failed: [(Int64, String)]
    }

    public let server: URL
    public let token: String
    public let database: AppDatabase
    public let session: URLSession

    public init(server: URL, token: String, database: AppDatabase, session: URLSession = .shared) {
        self.server = server
        self.token = token
        self.database = database
        self.session = session
    }

    /// Uploads every meeting changed since its last upload.
    public func syncChanged() async throws -> Report {
        let meetings = MeetingRepository(database: database)
        var report = Report(uploaded: 0, failed: [])
        for meeting in try meetings.needingSync() {
            guard let id = meeting.id else { continue }
            do {
                try await upload(meetingId: id)
                // Mark with the version we read, so edits made during the upload sync next time.
                try meetings.markSynced(id, at: meeting.updatedAt ?? Date())
                report.uploaded += 1
            } catch {
                report.failed.append((id, (error as? LocalizedError)?.errorDescription ?? "\(error)"))
            }
        }
        return report
    }

    public func upload(meetingId: Int64) async throws {
        let snapshot = try MeetingSnapshot.load(meetingId: meetingId, from: database)
        var request = authorized(url: meetingURL(snapshot.uid), method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try MeetingSnapshot.encoder.encode(snapshot)
        _ = try await HTTP.send(request, session: session)
    }

    public func delete(uid: String) async throws {
        _ = try await HTTP.send(authorized(url: meetingURL(uid), method: "DELETE"), session: session)
    }

    /// Uploads the meeting and returns a public, read-only link to its notes.
    public func share(meetingId: Int64) async throws -> URL {
        try await upload(meetingId: meetingId)
        guard let uid = try MeetingRepository(database: database).find(meetingId)?.uid else {
            throw OatError.notFound("meeting \(meetingId)")
        }
        let request = authorized(url: meetingURL(uid).appendingPathComponent("share"), method: "POST")
        let (data, _) = try await HTTP.send(request, session: session)
        struct Response: Decodable { let url: URL }
        return try JSONDecoder().decode(Response.self, from: data).url
    }

    public func unshare(uid: String) async throws {
        let request = authorized(url: meetingURL(uid).appendingPathComponent("share"), method: "DELETE")
        _ = try await HTTP.send(request, session: session)
    }

    private func meetingURL(_ uid: String) -> URL {
        server.appendingPathComponent("v1/meetings").appendingPathComponent(uid)
    }

    private func authorized(url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60
        return request
    }
}
