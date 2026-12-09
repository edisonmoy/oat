import Foundation
@testable import OatCore
import XCTest

final class EventMatcherTests: XCTestCase {
    // 11:56, like the call in the bug report.
    let now = Date(timeIntervalSince1970: 1_765_310_160)
    func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    func event(_ title: String, _ start: Double, _ end: Double, link: String? = nil,
               declined: Bool = false) -> CalendarContext {
        CalendarContext(eventId: title, title: title, start: at(start), end: at(end),
                        hasVideoLink: link != nil, callIds: link.map(CallIdentity.ids(inText:)) ?? [],
                        declined: declined)
    }

    var calendar: [CalendarContext] {
        [event("DLA Standup", -11, 4, link: "https://meet.google.com/dla-stnd-upp"),
         event("Glide All-Hands", 4, 64, link: "Join: https://meet.google.com/all-hand-sss"),
         event("Team Lunch", 64, 124)]
    }

    func testCallIdsFromEventText() {
        let text = """
        Join with Google Meet: https://meet.google.com/yin-ssnx-and
        Or Zoom https://acme.zoom.us/j/81234567890?pwd=x and https://zoom.us/my/12345678901
        Teams https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0
        """
        XCTAssertEqual(CallIdentity.ids(inText: text),
                       ["meet:yin-ssnx-and", "zoom:81234567890", "zoom:12345678901",
                        "teams:19%3ameeting_abc%40thread.v2"])
        XCTAssertTrue(CallIdentity.ids(inText: "Room 4B, no link").isEmpty)
    }

    func testCallIdsFromWindowTitles() {
        XCTAssertEqual(CallIdentity.ids(inWindowTitles: ["Meet - yin-ssnx-and - Google Chrome"]), ["meet:yin-ssnx-and"])
        XCTAssertEqual(CallIdentity.ids(inWindowTitles: ["Zoom Meeting ID: 812 3456 7890"]), ["zoom:81234567890"])
        // Words that merely look hyphenated aren't Meet codes.
        XCTAssertTrue(CallIdentity.ids(inWindowTitles: ["Pull requests · nine-tails-fox", "Inbox"]).isEmpty)
    }

    func testTheReportedBugAnUnscheduledMeetIsNotTheStandup() {
        // In a Meet that no event links to: don't borrow the standup's name.
        let match = EventMatcher.match(calendar, at: now, windowTitles: ["Meet - yin-ssnx-and", "Glide - Calendar"])
        XCTAssertNil(match)
    }

    func testMeetCodePicksTheRightEvent() {
        let match = EventMatcher.match(calendar, at: now, windowTitles: ["Meet - all-hand-sss"])
        XCTAssertEqual(match?.title, "Glide All-Hands")
    }

    func testRecurringLinkPicksTheOccurrenceNearNow() {
        let events = [event("Standup (yesterday)", -1440, -1425, link: "meet.google.com/dla-stnd-upp"),
                      event("Standup", -11, 4, link: "meet.google.com/dla-stnd-upp")]
        XCTAssertEqual(EventMatcher.match(events, at: now, windowTitles: ["Meet - dla-stnd-upp"])?.title, "Standup")
    }

    func testWindowTitleNamesTheEvent() {
        let match = EventMatcher.match(calendar, at: now, windowTitles: ["Glide All-Hands | Microsoft Teams"])
        XCTAssertEqual(match?.title, "Glide All-Hands")
    }

    func testByTimePrefersTheStartClosestToNow() {
        // Joining at 11:56: the 12:00 all-hands, not the standup ending at 12:00.
        XCTAssertEqual(EventMatcher.match(calendar, at: now)?.title, "Glide All-Hands")
        // Mid-standup, nothing else close.
        XCTAssertEqual(EventMatcher.match(calendar, at: at(-8))?.title, "DLA Standup")
    }

    func testAnEventThatIsOverIsNeverNow() {
        // The menu bar's "Now:" line after the standup ended (12:00) and
        // before anything else is close.
        let morning = [event("DLA Standup", -11, 4, link: "https://meet.google.com/dla-stnd-upp")]
        XCTAssertNil(EventMatcher.match(morning, at: at(4)))
        XCTAssertNil(EventMatcher.match(morning, at: at(90)))
        XCTAssertNil(EventMatcher.match(calendar, at: at(200)))
        // Once the all-hands ends, lunch is what's on.
        XCTAssertEqual(EventMatcher.match(calendar, at: at(65))?.title, "Team Lunch")
    }

    func testByTimePrefersCallsAndSkipsDeclined() {
        let events = [event("Focus time", -30, 30), event("1:1", -2, 28, link: "zoom.us/j/123456789"),
                      event("Board meeting", 0, 60, link: "zoom.us/j/987654321", declined: true)]
        XCTAssertEqual(EventMatcher.match(events, at: now)?.title, "1:1")
        XCTAssertNil(EventMatcher.match([event("Later", 30, 60)], at: now))
    }

    func testNearbyForTheChangeEventMenu() {
        let titles = EventMatcher.nearby(calendar + [event("Tomorrow", 1440, 1500), event("Declined", 0, 30, declined: true)],
                                         at: now).map(\.title)
        XCTAssertEqual(titles, ["DLA Standup", "Glide All-Hands", "Team Lunch"])
    }
}

final class CallWindowDetectionTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_765_310_000)
    let chrome = AudioClientApp(bundleId: "com.google.Chrome", name: "Google Chrome")

    func testCallWindows() {
        XCTAssertTrue(CallIdentity.isCallWindow(["Meet - yin-ssnx-and"]))
        XCTAssertTrue(CallIdentity.isCallWindow(["Meet: Weekly sync"]))
        XCTAssertTrue(CallIdentity.isCallWindow(["Zoom Meeting"]))
        XCTAssertFalse(CallIdentity.isCallWindow(["Inbox (3) - Gmail", "Meeting notes.docx"]))
    }

    func testUnscheduledMeetInABrowserIsStillACall() {
        var detector = MeetingDetector(mode: .automatic)
        _ = detector.micClientsChanged([chrome], at: start)
        // No calendar event, but a Meet tab is on screen.
        XCTAssertEqual(detector.tick(at: start.addingTimeInterval(1), calendar: nil, callWindowOpen: true), [])
        let actions = detector.tick(at: start.addingTimeInterval(5), calendar: nil, callWindowOpen: true)
        guard case .start(let meeting)? = actions.first else { return XCTFail("expected a start, got \(actions)") }
        XCTAssertEqual(meeting.app?.name, "Chrome")
        XCTAssertNil(meeting.calendar)
    }

    func testBrowserMicWithoutACallWindowIsNotACall() {
        var detector = MeetingDetector(mode: .automatic)
        _ = detector.micClientsChanged([chrome], at: start)
        XCTAssertEqual(detector.tick(at: start.addingTimeInterval(10), calendar: nil, callWindowOpen: false), [])
    }
}
