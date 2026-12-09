import OatCore
import XCTest
@testable import Oat

@MainActor
final class UpdateCheckerTests: XCTestCase {
    let release = AppRelease(version: "9.0.0", pageURL: URL(string: "https://example.com/r")!,
                             downloadURL: URL(string: "https://example.com/Oat.dmg"))

    func testCheckNowPublishesAnUpdate() async {
        let release = release
        let checker = UpdateChecker(currentVersion: "0.2.0") { current in
            XCTAssertEqual(current, "0.2.0")
            return release
        }
        await checker.checkNow()
        XCTAssertEqual(checker.available, release)
    }

    func testFailedCheckKeepsWhatWeKnew() async {
        let release = release
        let calls = Counter()
        let checker = UpdateChecker(currentVersion: "0.2.0") { _ in
            if await calls.next() == 1 { return release }
            throw URLError(.notConnectedToInternet)
        }
        await checker.checkNow()
        await checker.checkNow()
        XCTAssertEqual(checker.available, release)
    }

    func testLoopChecksOnlyWhileEnabled() async throws {
        let calls = Counter()
        let checker = UpdateChecker(currentVersion: "0.2.0") { _ in
            _ = await calls.next()
            return nil
        }
        var enabled = false
        checker.start(every: .milliseconds(20)) { enabled }
        try await Task.sleep(for: .milliseconds(100))
        let whileDisabled = await calls.value
        XCTAssertEqual(whileDisabled, 0)
        enabled = true
        try await Task.sleep(for: .milliseconds(150))
        checker.stop()
        let afterStop = await calls.value
        XCTAssertGreaterThan(afterStop, 0)
        try await Task.sleep(for: .milliseconds(100))
        let later = await calls.value
        XCTAssertEqual(later, afterStop, "no checks after stop()")
        XCTAssertNil(checker.available)
    }

    func testBundleVersionAndDefaultInit() async {
        XCTAssertFalse(UpdateChecker.bundleVersion.isEmpty)
        XCTAssertEqual(UpdateChecker().currentVersion, UpdateChecker.bundleVersion)
        // The real lookup (GitHub's public API). Nothing is newer than 999, and
        // being offline or rate-limited is swallowed, so this never flakes.
        let real = UpdateChecker(currentVersion: "999.0.0")
        await real.checkNow()
        XCTAssertNil(real.available)
    }
}

private actor Counter {
    private(set) var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}
