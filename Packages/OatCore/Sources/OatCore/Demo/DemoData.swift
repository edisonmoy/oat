import Foundation

/// Sample meetings for trying Oat's tools without recording anything:
/// `oatctl seed-demo`. Every meeting is clearly titled as a demo.
public enum DemoData {
    public static func seed(into database: AppDatabase, root: URL?, now: Date = Date()) throws -> [Int64] {
        let meetings = MeetingRepository(database: database)
        let notes = NoteRepository(database: database)
        let transcripts = TranscriptRepository(database: database)
        let attendees = AttendeeRepository(database: database)
        let folders = FolderRepository(database: database)
        let recordings = RecordingRepository(database: database)
        let insights = InsightRepository(database: database)
        try TemplateRepository(database: database).seedDefaultsIfEmpty()

        let sales = try folders.findOrCreate(name: "Sales")
        let team = try folders.findOrCreate(name: "Team")
        let day: TimeInterval = 86_400
        var ids: [Int64] = []

        for demo in samples {
            let start = now.addingTimeInterval(-demo.daysAgo * day)
            var meeting = try meetings.create(
                title: demo.title, startedAt: start, status: .ready, sourceApp: demo.app,
                folderId: demo.folder == "Sales" ? sales.id : team.id
            )
            let id = meeting.id!
            ids.append(id)
            let end = start.addingTimeInterval((demo.lines.last?.1 ?? 0) + 8)
            try meetings.setEnded(id, at: end)
            meeting.endedAt = end
            try attendees.replaceAll(for: id, attendees: demo.attendees.map { Attendee(meetingId: id, name: $0.0, email: $0.1) })
            try notes.saveRawNote(meetingId: id, markdown: demo.raw)
            try notes.saveEnhancedNote(meetingId: id, markdown: demo.enhanced)
            let segments = demo.lines.map { line in
                TranscriptSegmentRecord(meetingId: id, speaker: line.0, startTime: line.1,
                                        endTime: line.1 + max(2, Double(line.2.split(separator: " ").count) * 0.4), text: line.2)
            }
            try transcripts.replaceAll(meetingId: id, segments: segments)
            try insights.save(InsightAnalyzer.analyze(meetingId: id, segments: segments,
                                                      rawNotes: demo.raw, enhancedNotes: demo.enhanced))

            if let root {
                // A tiny silent WAV per track so get_recording has real files to point at.
                let dir = OatPaths.recordingsDirectory(root: root).appendingPathComponent("\(id)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for name in ["mic.wav", "system.wav"] {
                    try silentWAV(seconds: 1).write(to: dir.appendingPathComponent(name))
                }
                let rec = try recordings.create(meetingId: id, micPath: "\(id)/mic.wav",
                                                systemPath: "\(id)/system.wav", startedAt: start)
                try recordings.updateDuration(rec.id!, duration: end.timeIntervalSince(start))
                try recordings.updateSize(rec.id!, sizeBytes: 2 * Int64(silentWAV(seconds: 1).count))
            }
        }
        return ids
    }

    /// 16 kHz mono 16-bit PCM silence.
    static func silentWAV(seconds: Int) -> Data {
        let samples = 16_000 * seconds
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + samples * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(16_000)); append(UInt32(32_000)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(samples * 2))
        data.append(Data(count: samples * 2))
        return data
    }

    struct Sample {
        let title: String
        let daysAgo: Double
        let app: String
        let folder: String
        let attendees: [(String, String?)]
        let raw: String
        let enhanced: String
        let lines: [(String, Double, String)] // swiftlint:disable:this large_tuple
    }

    static let samples: [Sample] = [
        Sample(
            title: "[Demo] Acme discovery call",
            daysAgo: 6, app: "Zoom", folder: "Sales",
            attendees: [("Dana Whitfield", "dana@acme-demo.com"), ("Raj Patel", "raj@acme-demo.com")],
            raw: "- 40 reps, onboarding takes 3 weeks\n- hates current CRM sync\n- budget Q3?",
            enhanced: """
            ## Context
            Acme runs a 40-person sales team. New reps take about three weeks to ramp.

            ## Pains
            - CRM sync breaks weekly and reps re-enter notes by hand
            - Managers can't see call quality

            ## Decisions
            - Run a two-week pilot with Raj's team

            ## Action items
            - **Dana**: send the security questionnaire by Friday
            - **Me**: share pilot pricing and the onboarding plan
            - [ ] Book a follow-up with Raj for next Tuesday
            """,
            lines: [
                ("me", 2, "Thanks for making time. Can you walk me through how your team handles onboarding today?"),
                ("them", 9, "Sure. We have about forty reps and onboarding takes roughly three weeks "
                    + "before someone is productive."),
                ("them", 18, "The biggest problem is our CRM sync. It breaks every week and reps re-enter "
                    + "their notes by hand, which is frustrating."),
                ("me", 30, "That sounds painful. How do managers review call quality right now?"),
                ("them", 36, "Honestly they can't. They listen to maybe one call a month."),
                ("me", 44, "Would a two-week pilot with one team be useful to test this?"),
                ("them", 50, "Yes, I'm excited about that. Raj's team would be perfect for a pilot."),
                ("them", 58, "I'll send over our security questionnaire by Friday."),
                ("me", 64, "Great, I'll share pilot pricing and the onboarding plan.")
            ]
        ),
        Sample(
            title: "[Demo] Acme pricing review",
            daysAgo: 2, app: "Google Meet", folder: "Sales",
            attendees: [("Dana Whitfield", "dana@acme-demo.com"), ("Morgan Lee", "morgan@acme-demo.com")],
            raw: "- pushback on price\n- wants annual discount\n- legal review slow",
            enhanced: """
            ## Summary
            Acme is concerned the per-seat price is too expensive for a 40-seat rollout.

            ## Objections
            - Price is above budget; they want an annual discount
            - Legal review is delayed by two weeks

            ## Next steps
            - **Me**: send a revised quote with annual pricing
            - **Morgan**: escalate the legal review internally
            """,
            lines: [
                ("them", 3, "I have to be honest, the per seat price is too expensive for us at forty seats."),
                ("me", 11, "Understood. What budget range were you working with?"),
                ("them", 16, "We were thinking closer to twenty percent lower, and we'd want an annual discount."),
                ("them", 25, "Also our legal review is delayed, probably two more weeks. I'm worried about the timeline."),
                ("me", 34, "I can send a revised quote with annual pricing today."),
                ("them", 40, "That would help. I'll escalate the legal review on our side.")
            ]
        ),
        Sample(
            title: "[Demo] 1:1 with Sam",
            daysAgo: 1, app: "Slack", folder: "Team",
            attendees: [("Sam Ortiz", "sam@oat-demo.dev")],
            raw: "- Sam wants to lead the search project\n- perf review next month",
            enhanced: """
            ## Discussion
            - Sam shipped the transcript export and wants to lead the search project next.
            - Performance reviews are next month.

            ## Action items
            - [ ] Me: write up the search project brief
            - [x] Sam: finish the export docs
            """,
            lines: [
                ("me", 1, "How did the transcript export launch go?"),
                ("them", 5, "It went great. We shipped on time and support tickets dropped."),
                ("them", 12, "I'd love to lead the search project next if that works."),
                ("me", 18, "I think that's a great fit. I'll write up the project brief this week.")
            ]
        ),
        Sample(
            title: "[Demo] Team standup",
            daysAgo: 0.2, app: "Zoom", folder: "Team",
            attendees: [("Sam Ortiz", "sam@oat-demo.dev"), ("Priya Shah", "priya@oat-demo.dev")],
            raw: "- Priya blocked on API keys",
            enhanced: """
            ## Updates
            - **Sam**: search indexing prototype works on 10k meetings
            - **Priya**: blocked on staging API keys

            ## Blockers
            - Staging API keys

            ## Action items
            - **Me**: get Priya the staging API keys today
            """,
            lines: [
                ("them", 1, "Yesterday I got the search indexing prototype working on ten thousand meetings."),
                ("them", 9, "I'm blocked on the staging API keys, still waiting on those."),
                ("me", 15, "I'll get you the staging keys today.")
            ]
        )
    ]
}
