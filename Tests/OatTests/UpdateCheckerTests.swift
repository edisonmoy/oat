import OatCore
import XCTest
@testable import Oat

@MainActor
final class UpdateCheckerTests: XCTestCase {
    let sample = AppRelease(version: "9.0.0", pageURL: URL(string: "https://example.com/r")!,
                             downloadURL: URL(string: "https://example.com/Oat.dmg"))

    func testCheckNowPublishesAnUpdate() async {
        let sample = sample
        let checker = UpdateChecker(currentVersion: "0.2.0") { current in
            XCTAssertEqual(current, "0.2.0")
            return sample
        }
        await checker.checkNow()
        XCTAssertEqual(checker.available, sample)
    }

    func testFailedCheckKeepsWhatWeKnew() async {
        let sample = sample
        let calls = Counter()
        let checker = UpdateChecker(currentVersion: "0.2.0") { _ in
            if await calls.next() == 1 { return sample }
            throw URLError(.notConnectedToInternet)
        }
        await checker.checkNow()
        await checker.checkNow()
        XCTAssertEqual(checker.available, sample)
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
        // A check that had already started may still land; give it time.
        try await Task.sleep(for: .milliseconds(50))
        let afterStop = await calls.value
        XCTAssertGreaterThan(afterStop, 0)
        try await Task.sleep(for: .milliseconds(150))
        let later = await calls.value
        XCTAssertEqual(later, afterStop, "no checks after stop()")
        XCTAssertNil(checker.available)
    }

    func testVersionFromInfoPlist() {
        XCTAssertEqual(UpdateChecker.version(from: ["CFBundleShortVersionString": "1.2.3"]), "1.2.3")
        XCTAssertEqual(UpdateChecker.version(from: [:]), "0")
        XCTAssertEqual(UpdateChecker.version(from: nil), "0")
    }

    func testChecksDaily() {
        XCTAssertEqual(UpdateChecker.daily, .seconds(86_400))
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

@MainActor
final class AppUpdaterTests: XCTestCase {
    func testBuildsWithoutAKeyLeaveUpdatingToTheLink() {
        // Local and test builds have no SUPublicEDKey.
        for key in [nil, ""] as [String?] {
            let updater = AppUpdater(publicKey: key)
            XCTAssertFalse(updater.isEnabled)
            updater.start(automatic: true)
            updater.setAutomatic(false)
            updater.checkForUpdates()
        }
        XCTAssertFalse(AppUpdater().isEnabled, "the test host carries no update key")
    }
}
