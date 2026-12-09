import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import OatCore
import XCTest

final class UpdateCheckTests: XCTestCase {
    let releaseJSON = """
    {"tag_name": "v0.3.0", "html_url": "https://github.com/edisonmoy/oat/releases/tag/v0.3.0",
     "assets": [{"name": "Oat-0.3.0.zip", "browser_download_url": "https://example.com/Oat.zip"},
                {"name": "Oat-0.3.0.dmg", "browser_download_url": "https://example.com/Oat-0.3.0.dmg"}]}
    """

    func testVersionOrdering() {
        XCTAssertTrue(UpdateCheck.isNewer("0.3.0", than: "0.2.0"))
        XCTAssertTrue(UpdateCheck.isNewer("v0.10.0", than: "0.9.1"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0", than: "0.99.99"))
        XCTAssertTrue(UpdateCheck.isNewer("0.2.1", than: "0.2"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.2", than: "1.2.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.2.0", than: "0.3.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.3.0-beta.1", than: "0.3.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.3.0+build.7", than: "0.3.0"))
    }

    func testParsePicksTheDMG() throws {
        let parsed = try UpdateCheck.parse(Data(releaseJSON.utf8))
        XCTAssertEqual(parsed.version, "0.3.0")
        XCTAssertEqual(parsed.pageURL.absoluteString, "https://github.com/edisonmoy/oat/releases/tag/v0.3.0")
        XCTAssertEqual(parsed.downloadURL?.absoluteString, "https://example.com/Oat-0.3.0.dmg")
        let noAssets = #"{"tag_name": "0.4.0", "html_url": "https://example.com/r", "assets": []}"#
        XCTAssertNil(try UpdateCheck.parse(Data(noAssets.utf8)).downloadURL)
    }

    var seen: URLRequest?

    /// A check answered by a canned response (same mock as ClaudeClientTests).
    func check(status: Int, body: String) -> UpdateCheck {
        let session = MockURLProtocol.session { [unowned self] request in
            self.seen = request
            return (status, Data(body.utf8))
        }
        return UpdateCheck(session: session)
    }

    func testUpdateOnlyWhenNewer() async throws {
        let update = try await check(status: 200, body: releaseJSON).update(from: "0.2.0")
        XCTAssertEqual(update?.version, "0.3.0")
        XCTAssertEqual(seen?.url, UpdateCheck.latestReleaseURL)
        XCTAssertEqual(seen?.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        let none = try await check(status: 200, body: releaseJSON).update(from: "0.3.0")
        XCTAssertNil(none)
    }

    func testNoReleaseYetAndErrors() async throws {
        let missing = try await check(status: 404, body: "").latest()
        XCTAssertNil(missing)
        do {
            _ = try await check(status: 500, body: "").latest()
            XCTFail("a 500 should throw")
        } catch {}
    }

    func testSettingDefaultsOnAndSurvivesOldSaves() throws {
        XCTAssertTrue(OatSettings().checkForUpdates)
        let old = try JSONDecoder().decode(OatSettings.self, from: Data(#"{"launchAtLogin": true}"#.utf8))
        XCTAssertTrue(old.checkForUpdates)
        var off = OatSettings()
        off.checkForUpdates = false
        let roundTrip = try JSONDecoder().decode(OatSettings.self, from: JSONEncoder().encode(off))
        XCTAssertFalse(roundTrip.checkForUpdates)
    }
}
