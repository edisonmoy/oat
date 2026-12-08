import XCTest
@testable import OatCore

final class MeetingDetectorTests: XCTestCase {
    let zoom = AudioClientApp(bundleId: "us.zoom.xos", name: "zoom.us")
    let chrome = AudioClientApp(bundleId: "com.google.Chrome", name: "Google Chrome")
    let dictation = AudioClientApp(bundleId: "com.apple.SpeechRecognitionCore", name: "Dictation")
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testPromptsAfterDebounceForCallApp() {
        var d = MeetingDetector(mode: .prompt)
        XCTAssertEqual(d.micClientsChanged([zoom], at: at(0)), [])
        XCTAssertEqual(d.tick(at: at(1), calendar: nil), [])
        let actions = d.tick(at: at(3), calendar: nil)
        guard case .prompt(let meeting)? = actions.first else { return XCTFail("expected prompt, got \(actions)") }
        XCTAssertEqual(meeting.app?.name, "Zoom")
        XCTAssertEqual(meeting.suggestedTitle, "Zoom call")
        // Only once.
        XCTAssertEqual(d.tick(at: at(10), calendar: nil), [])
    }

    func testIgnoresNonCallApps() {
        var d = MeetingDetector(mode: .automatic)
        _ = d.micClientsChanged([dictation], at: at(0))
        XCTAssertEqual(d.tick(at: at(30), calendar: nil), [])
    }

    func testBrowserNeedsCalendarVideoLink() {
        var d = MeetingDetector(mode: .automatic)
        _ = d.micClientsChanged([chrome], at: at(0))
        XCTAssertEqual(d.tick(at: at(10), calendar: nil), [])

        let event = CalendarContext(eventId: "e1", title: "Design review", start: at(-60), end: at(1800), hasVideoLink: true)
        // The calendar arrives: browser now counts as a call, debounce starts when it qualifies.
        _ = d.tick(at: at(11), calendar: event)
        _ = d.micClientsChanged([chrome], at: at(12))
        let actions = d.tick(at: at(16), calendar: event)
        guard case .start(let meeting)? = actions.first else { return XCTFail("expected start, got \(actions)") }
        XCTAssertEqual(meeting.suggestedTitle, "Design review")
        XCTAssertEqual(meeting.app?.name, "Chrome")
    }

    func testBrowserWithoutCalendarPromptsWhenTreatedAsCall() {
        var d = MeetingDetector(mode: .automatic)
        d.treatBrowsersAsCalls = true
        _ = d.micClientsChanged([chrome], at: at(0))
        let actions = d.tick(at: at(5), calendar: nil)
        // Not clear enough to auto-start without a calendar link: prompt instead.
        guard case .prompt? = actions.first else { return XCTFail("expected prompt, got \(actions)") }
    }

    func testAutomaticStartsAndStopsAfterGrace() {
        var d = MeetingDetector(mode: .automatic)
        _ = d.micClientsChanged([zoom], at: at(0))
        guard case .start? = d.tick(at: at(4), calendar: nil).first else { return XCTFail("expected .start") }
        XCTAssertTrue(d.isRecording)

        // Mic released briefly (mute toggles), then back: no stop.
        _ = d.micClientsChanged([], at: at(100))
        XCTAssertEqual(d.tick(at: at(130), calendar: nil), [])
        _ = d.micClientsChanged([zoom], at: at(140))
        XCTAssertEqual(d.tick(at: at(195), calendar: nil), [])

        // Call ends.
        _ = d.micClientsChanged([], at: at(300))
        XCTAssertEqual(d.tick(at: at(330), calendar: nil), [])
        let actions = d.tick(at: at(361), calendar: nil)
        guard case .stop? = actions.first else { return XCTFail("expected stop, got \(actions)") }
        XCTAssertFalse(d.isRecording)
    }

    func testUserStartedRecordingIsNeverAutoStopped() {
        var d = MeetingDetector(mode: .automatic)
        d.userStartedRecording()
        _ = d.micClientsChanged([zoom], at: at(0))
        _ = d.micClientsChanged([], at: at(10))
        XCTAssertEqual(d.tick(at: at(1000), calendar: nil), [])
        XCTAssertTrue(d.isRecording)
    }

    func testDismissSuppressesUntilMicReleased() {
        var d = MeetingDetector(mode: .prompt)
        _ = d.micClientsChanged([zoom], at: at(0))
        guard case .prompt? = d.tick(at: at(5), calendar: nil).first else { return XCTFail("expected .prompt") }
        d.userDismissedPrompt()
        XCTAssertEqual(d.tick(at: at(60), calendar: nil), [])

        // Next call: prompts again.
        _ = d.micClientsChanged([], at: at(100))
        _ = d.micClientsChanged([zoom], at: at(200))
        guard case .prompt? = d.tick(at: at(205), calendar: nil).first else { return XCTFail("expected .prompt") }
    }

    func testPromptWithdrawnWhenCallEndsUnanswered() {
        var d = MeetingDetector(mode: .prompt)
        _ = d.micClientsChanged([zoom], at: at(0))
        guard case .prompt? = d.tick(at: at(5), calendar: nil).first else { return XCTFail("expected .prompt") }
        XCTAssertEqual(d.micClientsChanged([], at: at(20)), [.withdrawPrompt])
    }

    func testAcceptedPromptIsStoppedByDetector() {
        var d = MeetingDetector(mode: .prompt)
        _ = d.micClientsChanged([zoom], at: at(0))
        _ = d.tick(at: at(5), calendar: nil)
        d.userAcceptedPrompt()
        _ = d.micClientsChanged([], at: at(50))
        guard case .stop? = d.tick(at: at(111), calendar: nil).first else { return XCTFail("expected .stop") }
    }

    func testStoppingEarlyDoesNotRepromptSameCall() {
        var d = MeetingDetector(mode: .prompt)
        _ = d.micClientsChanged([zoom], at: at(0))
        _ = d.tick(at: at(5), calendar: nil)
        d.userAcceptedPrompt()
        d.recordingStopped()
        XCTAssertEqual(d.tick(at: at(100), calendar: nil), [])
    }

    func testOffModeDoesNothing() {
        var d = MeetingDetector(mode: .off)
        _ = d.micClientsChanged([zoom], at: at(0))
        XCTAssertEqual(d.tick(at: at(100), calendar: nil), [])
    }

    func testVideoLinkDetection() {
        XCTAssertTrue(MeetingDetector.containsVideoLink("Join: https://acme.zoom.us/j/123"))
        XCTAssertTrue(MeetingDetector.containsVideoLink("https://meet.google.com/abc-defg-hij"))
        XCTAssertTrue(MeetingDetector.containsVideoLink("https://teams.microsoft.com/l/meetup-join/..."))
        XCTAssertFalse(MeetingDetector.containsVideoLink("Conference room 4B"))
        XCTAssertFalse(MeetingDetector.containsVideoLink(nil))
    }

    func testDetectedMeetingTitleFallback() {
        XCTAssertEqual(DetectedMeeting(app: nil, calendar: nil).suggestedTitle, "Untitled meeting")
    }

    func testNormalizeHelperBundleIds() {
        XCTAssertEqual(MeetingDetector.normalizeBundleId("com.google.Chrome.helper"), "com.google.Chrome")
        XCTAssertEqual(MeetingDetector.normalizeBundleId("com.google.Chrome.helper.Renderer"), "com.google.Chrome")
        XCTAssertEqual(MeetingDetector.normalizeBundleId("com.microsoft.teams2.helper"), "com.microsoft.teams2")
        XCTAssertEqual(MeetingDetector.normalizeBundleId("com.apple.WebKit.GPU"), "com.apple.Safari")
        XCTAssertEqual(MeetingDetector.normalizeBundleId("us.zoom.xos"), "us.zoom.xos")
    }
}
