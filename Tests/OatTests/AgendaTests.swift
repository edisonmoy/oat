import XCTest
@testable import Oat

final class AgendaTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testByDayGroupsConsecutiveItemsOnTheSameDay() {
        let items = [date(2026, 12, 10, 9), date(2026, 12, 10, 18), date(2026, 12, 11, 10), date(2026, 12, 13, 18)]
        let groups = Agenda.byDay(items, calendar: calendar) { $0 }
        XCTAssertEqual(groups.map(\.items.count), [2, 1, 1])
        XCTAssertEqual(groups[0].id, calendar.startOfDay(for: items[0]))
        XCTAssertTrue(Agenda.byDay([Date](), calendar: calendar) { $0 }.isEmpty)
    }

    func testPeople() {
        XCTAssertEqual(Agenda.people([]), "Me")
        XCTAssertEqual(Agenda.people(["Steve"]), "Steve")
        XCTAssertEqual(Agenda.people(["Ann", "Bob"]), "Ann & Bob")
        XCTAssertEqual(Agenda.people(["Suzanne", "Scott", "Kent"]), "Suzanne, Scott & Kent")
        XCTAssertEqual(Agenda.people(["Ann", "Bob", "Cara", "Dan", "Eve"]), "Ann, Bob & 3 others")
    }

    func testCountdown() {
        let now = date(2026, 12, 10, 9, 10)
        XCTAssertEqual(Agenda.countdown(to: now.addingTimeInterval(-60), from: now), "now")
        XCTAssertEqual(Agenda.countdown(to: now, from: now), "now")
        XCTAssertEqual(Agenda.countdown(to: now.addingTimeInterval(5 * 60), from: now), "in 5m")
        XCTAssertEqual(Agenda.countdown(to: now.addingTimeInterval(4 * 60 + 10), from: now), "in 5m")
        XCTAssertEqual(Agenda.countdown(to: now.addingTimeInterval(2 * 3600), from: now), "in 2h")
        XCTAssertEqual(Agenda.countdown(to: date(2026, 12, 10, 18), from: now), "in 8h 50m")
    }

    private func heading(_ day: Date) -> String {
        Agenda.dayHeading(day, now: date(2026, 12, 10, 9), calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    func testDayHeading() {
        XCTAssertEqual(heading(date(2026, 12, 10, 20)), "Today")
        XCTAssertEqual(heading(date(2026, 12, 11)), "Tomorrow")
        XCTAssertEqual(heading(date(2026, 12, 9)), "Yesterday")
        XCTAssertEqual(heading(date(2026, 12, 4)), "Fri, Dec 4")
        XCTAssertEqual(heading(date(2025, 9, 19)), "Fri, Sep 19, 2025")
    }

    func testMenuBarTitle() {
        let now = date(2026, 12, 10, 9)
        XCTAssertEqual(Agenda.menuBarTitle("Standup", start: now.addingTimeInterval(600), now: now), "Standup · in 10m")
        XCTAssertEqual(Agenda.menuBarTitle("Thesis Holiday Party 2026", start: now.addingTimeInterval(480), now: now),
                       "Thesis Holiday Pa… · in 8m")
        XCTAssertEqual(Agenda.menuBarTitle("Standup", start: now.addingTimeInterval(-120), now: now), "Standup · now")
        XCTAssertNil(Agenda.menuBarTitle("Later", start: now.addingTimeInterval(2 * 3600), now: now))
        XCTAssertNil(Agenda.menuBarTitle("Long over", start: now.addingTimeInterval(-600), now: now))
    }

    func testFirstName() {
        XCTAssertEqual(Agenda.firstName("Edison Moy"), "Edison")
        XCTAssertEqual(Agenda.firstName("Cher"), "Cher")
        XCTAssertNil(Agenda.firstName(""))
    }
}
