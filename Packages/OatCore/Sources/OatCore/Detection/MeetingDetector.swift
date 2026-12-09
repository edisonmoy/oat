import Foundation

/// An app that is using the microphone, as reported by Core Audio.
public struct AudioClientApp: Hashable, Sendable {
    public var bundleId: String
    public var name: String

    public init(bundleId: String, name: String) {
        self.bundleId = bundleId
        self.name = name
    }
}

/// A calendar event around now, as the detector sees it.
public struct CalendarContext: Hashable, Sendable {
    public var eventId: String
    public var title: String
    public var start: Date
    public var end: Date
    /// The event has a Zoom/Meet/Teams/… link, i.e. it's a call.
    public var hasVideoLink: Bool
    public var attendees: [PersonRef]
    /// Calls the event links to, e.g. "meet:abc-defg-hij" (see `CallIdentity`).
    public var callIds: Set<String>
    /// The user said no to it.
    public var declined: Bool

    public init(eventId: String, title: String, start: Date, end: Date, hasVideoLink: Bool,
                attendees: [PersonRef] = [], callIds: Set<String> = [], declined: Bool = false) {
        self.eventId = eventId
        self.title = title
        self.start = start
        self.end = end
        self.hasVideoLink = hasVideoLink
        self.attendees = attendees
        self.callIds = callIds
        self.declined = declined
    }
}

/// A meeting the detector thinks is happening.
public struct DetectedMeeting: Hashable, Sendable {
    public var app: AudioClientApp?
    public var calendar: CalendarContext?

    /// Best title: the calendar event, else "<App> call".
    public var suggestedTitle: String {
        if let calendar { return calendar.title }
        if let app { return "\(app.name) call" }
        return "Untitled meeting"
    }
}

public enum DetectionMode: String, Codable, Sendable, CaseIterable {
    /// Never react to meetings.
    case off
    /// Show a small "Start recording?" panel.
    case prompt
    /// Start recording on its own when it's clearly a call.
    case automatic
}

/// What the app should do next.
public enum DetectorAction: Equatable, Sendable {
    case prompt(DetectedMeeting)
    case start(DetectedMeeting)
    case withdrawPrompt
    case stop(reason: String)
}

/// Decides when a meeting starts and ends from microphone use and the
/// calendar. Pure logic: the app feeds it observations and acts on what it
/// returns, so every rule is unit-tested.
///
/// Rules:
/// * A dedicated call app (Zoom, Teams, FaceTime, …) holding the mic for
///   `debounce` seconds is a meeting.
/// * A browser holding the mic is a meeting only when a calendar event with a
///   video link is happening (Google Meet, Teams on the web), or when
///   `treatBrowsersAsCalls` is on. That skips dictation and voice notes.
/// * In `.automatic` mode a clear meeting starts recording; anything less
///   clear prompts. In `.prompt` mode it always prompts.
/// * A recording the detector started stops once no call app has held the
///   mic for `releaseGrace` seconds. Recordings the user started by hand are
///   never stopped automatically.
/// * Dismissing a prompt suppresses prompts until the mic is released.
public struct MeetingDetector: Sendable {
    public static let callApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.apple.FaceTime": "FaceTime",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
        "com.hnc.Discord": "Discord",
        "com.loom.desktop": "Loom",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "com.skype.skype": "Skype",
        "com.around.Around": "Around",
        "co.teamport.around": "Around",
        "com.gather.Gather": "Gather",
        "com.tuple.app": "Tuple",
        "com.pop.pop.app": "Pop"
    ]

    public static let browsers: [String: String] = [
        "com.google.Chrome": "Chrome",
        "com.google.Chrome.beta": "Chrome",
        "com.apple.Safari": "Safari",
        "company.thebrowser.Browser": "Arc",
        "company.thebrowser.dia": "Dia",
        "org.mozilla.firefox": "Firefox",
        "com.microsoft.edgemac": "Edge",
        "com.brave.Browser": "Brave",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "com.operasoftware.Opera": "Opera"
    ]

    public var mode: DetectionMode
    public var debounce: TimeInterval = 3
    public var releaseGrace: TimeInterval = 60
    public var treatBrowsersAsCalls = false

    // State
    private var activeApps: [AudioClientApp] = []
    private var activeSince: Date?
    private var lastCallActivity: Date?
    private var prompted = false
    private var suppressedUntilRelease = false
    private var recording: RecordingOwner = .none
    private var lastCalendar: CalendarContext?
    private var lastCallWindowOpen = false

    private enum RecordingOwner: Equatable { case none, detector, user }

    public init(mode: DetectionMode = .prompt) {
        self.mode = mode
    }

    public var isRecording: Bool { recording != .none }

    // MARK: - Inputs

    /// The set of apps (other than Oat) using the mic changed.
    public mutating func micClientsChanged(_ apps: [AudioClientApp], at now: Date) -> [DetectorAction] {
        let wasCall = callApp(in: activeApps) != nil
        activeApps = apps
        let isCall = callApp(in: apps) != nil
        if isCall || wasCall {
            // The moment a call app releases the mic is the last time it was active.
            lastCallActivity = now
        }
        if isCall {
            if !wasCall { activeSince = now }
        } else {
            activeSince = nil
        }
        if apps.isEmpty {
            suppressedUntilRelease = false
        }
        var actions: [DetectorAction] = []
        if !isCall, prompted, recording == .none {
            prompted = false
            actions.append(.withdrawPrompt)
        }
        return actions + tick(at: now, calendar: lastCalendar, callWindowOpen: lastCallWindowOpen)
    }

    /// Call every few seconds with the event happening now (if any), and
    /// whether a call window (a Meet tab, a Zoom meeting) is on screen.
    public mutating func tick(at now: Date, calendar: CalendarContext?, callWindowOpen: Bool = false) -> [DetectorAction] {
        lastCalendar = calendar
        lastCallWindowOpen = callWindowOpen
        guard mode != .off else { return [] }

        let app = callApp(in: activeApps)
        if app != nil {
            lastCallActivity = now
            // A browser can start counting as a call when its calendar event begins.
            if activeSince == nil { activeSince = now }
        } else {
            activeSince = nil
        }

        switch recording {
        case .detector:
            if app == nil, let last = lastCallActivity, now.timeIntervalSince(last) >= releaseGrace {
                recording = .none
                lastCallActivity = nil
                return [.stop(reason: "The call ended (no call app has used the mic for \(Int(releaseGrace)) s).")]
            }
            return []
        case .user:
            return []
        case .none:
            break
        }

        guard let app, let since = activeSince, now.timeIntervalSince(since) >= debounce,
              !prompted, !suppressedUntilRelease else {
            return []
        }
        let meeting = DetectedMeeting(app: app, calendar: calendar)
        let isBrowser = Self.browsers[app.bundleId] != nil
        let clear = !isBrowser || (calendar?.hasVideoLink ?? false) || callWindowOpen
        if mode == .automatic && clear {
            recording = .detector
            return [.start(meeting)]
        }
        prompted = true
        return [.prompt(meeting)]
    }

    /// The user accepted a prompt (or the app auto-started): the detector owns
    /// stopping this recording.
    public mutating func userAcceptedPrompt() {
        prompted = false
        recording = .detector
    }

    /// The user dismissed the prompt: don't ask again until the mic is released.
    public mutating func userDismissedPrompt() {
        prompted = false
        suppressedUntilRelease = true
    }

    /// The user started recording by hand. It will only stop by hand.
    public mutating func userStartedRecording() {
        prompted = false
        recording = .user
    }

    /// Recording stopped for any reason.
    public mutating func recordingStopped() {
        recording = .none
        // The call may still be going (user stopped early): don't re-prompt it.
        if callApp(in: activeApps) != nil { suppressedUntilRelease = true }
    }

    // MARK: - Helpers

    /// The first app that counts as a call right now.
    private func callApp(in apps: [AudioClientApp]) -> AudioClientApp? {
        if let app = apps.first(where: { Self.callApps[$0.bundleId] != nil }) {
            return AudioClientApp(bundleId: app.bundleId, name: Self.callApps[app.bundleId] ?? app.name)
        }
        if let browser = apps.first(where: { Self.browsers[$0.bundleId] != nil }),
           treatBrowsersAsCalls || lastCallWindowOpen || (lastCalendar?.hasVideoLink ?? false) {
            return AudioClientApp(bundleId: browser.bundleId, name: Self.browsers[browser.bundleId] ?? browser.name)
        }
        return nil
    }

    /// Maps the process CoreAudio reports to the app the user knows: browser
    /// and Electron helpers ("com.google.Chrome.helper", "….helper.Renderer")
    /// and WebKit's media processes (Safari) report their own bundle ids.
    public static func normalizeBundleId(_ id: String) -> String {
        if id.hasPrefix("com.apple.WebKit.") { return "com.apple.Safari" }
        var result = id
        let suffixes = [".helper.renderer", ".helper.gpu", ".helper.plugin", ".helper", ".framework.alerts"]
        if let suffix = suffixes.first(where: { result.lowercased().hasSuffix($0) }) {
            result = String(result.dropLast(suffix.count))
        }
        return result
    }

    /// True if `text` (an event's location, URL or notes) contains a call link.
    public static func containsVideoLink(_ text: String?) -> Bool {
        guard let text = text?.lowercased() else { return false }
        let hosts = ["zoom.us/", "meet.google.com/", "teams.microsoft.com/", "teams.live.com/",
                     "webex.com/", "whereby.com/", "around.co/", "facetime.apple.com/", "app.slack.com/huddle",
                     "chime.aws/", "gather.town/", "meet.jit.si/"]
        return hosts.contains { text.contains($0) }
    }
}
