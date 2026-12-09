import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A published build of the app, from GitHub Releases.
public struct AppRelease: Equatable, Sendable {
    /// Version without a leading "v", e.g. "0.3.0".
    public var version: String
    /// The release page, with notes and every download.
    public var pageURL: URL
    /// The DMG, if the release has one.
    public var downloadURL: URL?

    public init(version: String, pageURL: URL, downloadURL: URL?) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
    }
}

/// Asks GitHub whether a newer version of Oat has been released. Only the
/// public releases API is contacted, and nothing about the user is sent.
public struct UpdateCheck: Sendable {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/edisonmoy/oat/releases/latest")!

    let url: URL
    let session: URLSession

    public init(url: URL = UpdateCheck.latestReleaseURL, session: URLSession = .shared) {
        self.url = url
        self.session = session
    }

    /// The latest release, or nil if none has been published yet.
    public func latest() async throws -> AppRelease? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Oat", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return try Self.parse(data)
    }

    /// The latest release if it's newer than `current`.
    public func update(from current: String) async throws -> AppRelease? {
        guard let release = try await latest(), Self.isNewer(release.version, than: current) else { return nil }
        return release
    }

    static func parse(_ data: Data) throws -> AppRelease {
        let payload = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let dmg = payload.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        return AppRelease(version: normalize(payload.tag), pageURL: payload.page, downloadURL: dmg?.downloadURL)
    }

    /// Compares dotted versions numerically: "0.10.0" is newer than "0.9.1",
    /// "v1.2" equals "1.2.0". Anything after "-" or "+" is ignored.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = components(candidate)
        let rhs = components(current)
        for i in 0..<max(lhs.count, rhs.count) {
            let a = i < lhs.count ? lhs[i] : 0
            let b = i < rhs.count ? rhs[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func normalize(_ tag: String) -> String {
        tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
    }

    static func components(_ version: String) -> [Int] {
        let core = normalize(version).split(whereSeparator: { $0 == "-" || $0 == "+" }).first ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}

/// The parts of GitHub's release JSON that the update check reads.
private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let downloadURL: URL
        enum CodingKeys: String, CodingKey { case name, downloadURL = "browser_download_url" }
    }
    let tag: String
    let page: URL
    let assets: [Asset]
    enum CodingKeys: String, CodingKey { case tag = "tag_name", page = "html_url", assets }
}
