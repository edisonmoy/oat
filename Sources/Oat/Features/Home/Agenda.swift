import Foundation

/// Text and grouping for Home, the menu bar and meeting rows. Plain values
/// in, plain values out, so it's tested without a window or a calendar.
enum Agenda {
    /// One day's items.
    struct Day<Item>: Identifiable {
        let day: Date
        var items: [Item]
        var id: Date { day }
    }

    /// Items grouped by the day they fall on, days and items in input order.
    static func byDay<Item>(_ items: [Item], calendar: Calendar = .current, date: (Item) -> Date) -> [Day<Item>] {
        var groups: [Day<Item>] = []
        for item in items {
            let day = calendar.startOfDay(for: date(item))
            if let last = groups.indices.last, groups[last].day == day {
                groups[last].items.append(item)
            } else {
                groups.append(Day(day: day, items: [item]))
            }
        }
        return groups
    }

    /// "Suzanne, Scott & Kent"; four or more become "Ann, Bob & 3 others".
    /// Nobody else listed means it was just you.
    static func people(_ names: [String]) -> String {
        switch names.count {
        case 0: return "Me"
        case 1: return names[0]
        case 2, 3: return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
        default: return names.prefix(2).joined(separator: ", ") + " & \(names.count - 2) others"
        }
    }

    /// "in 8h 50m", "in 5m", "now" — how long until `start`.
    static func countdown(to start: Date, from now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes)m" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "in \(hours)h" : "in \(hours)h \(rest)m"
    }

    /// "Today", "Tomorrow", or the weekday and date ("Fri, Dec 4"); dates
    /// outside the current year get the year too.
    static func dayHeading(_ day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.abbreviated).month(.abbreviated).day()
        style.calendar = calendar
        style.locale = locale
        style.timeZone = calendar.timeZone
        if !calendar.isDate(day, equalTo: now, toGranularity: .year) { style = style.year() }
        return day.formatted(style)
    }

    /// The menu bar's "Thesis Holiday… · in 8m": the next event, if it starts
    /// within `window`, shortened to fit beside the icon.
    static func menuBarTitle(_ title: String, start: Date, now: Date,
                             window: TimeInterval = 3600, maxLength: Int = 18) -> String? {
        let until = start.timeIntervalSince(now)
        guard until > -300, until <= window else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let short = trimmed.count > maxLength
            ? trimmed.prefix(maxLength - 1).trimmingCharacters(in: .whitespaces) + "…"
            : trimmed
        return "\(short) · \(countdown(to: start, from: now))"
    }

    /// The first word of the Mac user's full name, for "Hi Edison".
    static func firstName(_ fullName: String) -> String? {
        fullName.split(separator: " ").first.map(String.init)
    }
}
