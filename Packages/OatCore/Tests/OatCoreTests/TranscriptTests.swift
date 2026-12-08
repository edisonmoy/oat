import XCTest
@testable import OatCore

final class TranscriptMergerTests: XCTestCase {
    private func seg(_ speaker: String, _ start: Double, _ end: Double, _ text: String, energy: Float? = nil) -> TranscriptSegment {
        TranscriptSegment(speaker: speaker, start: start, end: end, text: text, relativeEnergy: energy)
    }

    func testInterleavesByTime() {
        let result = TranscriptMerger().merge(
            mic: [seg("me", 0, 2, "Hi there"), seg("me", 10, 12, "Sounds good to me")],
            system: [seg("them", 3, 8, "Hello, can you hear me okay today")]
        )
        XCTAssertEqual(result.segments.map(\.speaker), ["me", "them", "me"])
        XCTAssertEqual(result.droppedEchoes, 0)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testDropsEchoOnQuieterChannel() {
        // The mic picked up the other side's speakers, quietly.
        let result = TranscriptMerger().merge(
            mic: [seg("me", 5.5, 9, "we should ship the pricing page next week", energy: 0.3)],
            system: [seg("them", 5, 9, "We should ship the pricing page next week.", energy: 1.2)]
        )
        XCTAssertEqual(result.segments.count, 1)
        XCTAssertEqual(result.segments.first?.speaker, "them")
        XCTAssertEqual(result.droppedEchoes, 1)
        XCTAssertFalse(result.warnings.isEmpty)
    }

    func testKeepsMicCopyWhenMicIsLouder() {
        // The meeting app played my own voice back into the system mix.
        let result = TranscriptMerger().merge(
            mic: [seg("me", 1, 4, "I can take the onboarding doc this sprint", energy: 1.5)],
            system: [seg("them", 1.2, 4, "I can take the onboarding doc this sprint", energy: 0.4)]
        )
        XCTAssertEqual(result.segments.map(\.speaker), ["me"])
    }

    func testDoesNotDropShortCommonReplies() {
        // "Yeah" on both sides is two people agreeing, not an echo.
        let result = TranscriptMerger().merge(
            mic: [seg("me", 1, 1.5, "Yeah")],
            system: [seg("them", 1.2, 1.6, "Yeah")]
        )
        XCTAssertEqual(result.segments.count, 2)
    }

    func testDoesNotDropDistantRepeats() {
        // Same sentence a minute apart is a real repeat.
        let result = TranscriptMerger().merge(
            mic: [seg("me", 0, 3, "let's circle back on the budget numbers")],
            system: [seg("them", 70, 73, "let's circle back on the budget numbers")]
        )
        XCTAssertEqual(result.segments.count, 2)
    }

    func testRealignsDriftedSystemClock() {
        // System timeline runs 120 s ahead; every them-line is also faintly echoed on the mic.
        var mic: [TranscriptSegment] = []
        var system: [TranscriptSegment] = []
        let phrases = [
            "the quarterly revenue target is twelve million dollars",
            "marketing wants another two weeks for the launch campaign",
            "engineering finished the migration to the new database cluster",
            "customer support tickets dropped by thirty percent this month",
            "we need a decision on the enterprise pricing tiers soon"
        ]
        for (i, phrase) in phrases.enumerated() {
            let t = Double(i) * 30
            system.append(seg("them", t + 120, t + 125, phrase, energy: 1))
            mic.append(seg("me", t, t + 5, phrase, energy: 0.2))          // echo
            mic.append(seg("me", t + 10, t + 14, "my own reply number \(i) about something else entirely", energy: 1))
        }
        let result = TranscriptMerger().merge(mic: mic, system: system)
        XCTAssertEqual(result.maxRealignment, 120, accuracy: 0.01)
        XCTAssertEqual(result.droppedEchoes, 5)
        // After realignment each them-line comes right before my reply.
        XCTAssertEqual(result.segments.map(\.speaker), Array(repeating: ["them", "me"], count: 5).flatMap { $0 })
        XCTAssertEqual(result.segments.first?.start ?? -1, 0, accuracy: 0.01)
        XCTAssertTrue(result.warnings.contains { $0.contains("drifted") })
    }

    func testMissingChannelWarns() {
        let micOnly = TranscriptMerger().merge(mic: [seg("me", 0, 1, "hello")], system: [])
        XCTAssertEqual(micOnly.segments.count, 1)
        XCTAssertTrue(micOnly.warnings.first?.contains("System audio") ?? false)

        let sysOnly = TranscriptMerger().merge(mic: [], system: [seg("them", 0, 1, "hello")])
        XCTAssertTrue(sysOnly.warnings.first?.contains("microphone") ?? false)

        let none = TranscriptMerger().merge(mic: [], system: [])
        XCTAssertTrue(none.segments.isEmpty)
        XCTAssertTrue(none.warnings.isEmpty)
    }

    func testWordSetIgnoresPunctuationAndCase() {
        XCTAssertEqual(TranscriptMerger.wordSet("Hello, WORLD! It's 2pm."), ["hello", "world", "it's", "2pm"])
    }
}

final class HallucinationFilterTests: XCTestCase {
    func testRemovesNonSpeechTagsAndLoops() {
        let input = [
            TranscriptSegment(speaker: "them", start: 0, end: 1, text: "[BLANK_AUDIO]"),
            TranscriptSegment(speaker: "them", start: 1, end: 2, text: "Thank you."),
            TranscriptSegment(speaker: "them", start: 2, end: 3, text: "thank you."),
            TranscriptSegment(speaker: "them", start: 3, end: 4, text: "Thank you."),
            TranscriptSegment(speaker: "them", start: 4, end: 5, text: "[ Silence ]"),
            TranscriptSegment(speaker: "me", start: 5, end: 6, text: "  Thank you.  "),
            TranscriptSegment(speaker: "me", start: 6, end: 7, text: "   ")
        ]
        let out = HallucinationFilter.clean(input)
        XCTAssertEqual(out.map(\.text), ["Thank you.", "Thank you."])
        XCTAssertEqual(out.map(\.speaker), ["them", "me"])
    }
}

final class TranscriptFormatterTests: XCTestCase {
    private func rec(_ speaker: String, _ start: Double, _ end: Double, _ text: String) -> TranscriptSegmentRecord {
        TranscriptSegmentRecord(meetingId: 1, speaker: speaker, startTime: start, endTime: end, text: text)
    }

    func testGroupsSameSpeakerAndBreaksOnPauseOrLength() {
        let lines = TranscriptFormatter.lines([
            rec("me", 0, 2, "One."),
            rec("me", 2.5, 4, "Two."),          // same line
            rec("me", 8, 9, "Three."),          // 4 s pause: new line
            rec("them", 9, 10, "Four."),
            rec("them", 10, 25, "Five."),
            rec("them", 25, 45, "Six.")         // would exceed 30 s line
        ])
        XCTAssertEqual(lines.map(\.text), ["One. Two.", "Three.", "Four. Five.", "Six."])
        XCTAssertEqual(lines[0].end, 4)
    }

    func testTextFormat() {
        let text = TranscriptFormatter.text([rec("me", 65, 66, "Hi"), rec("them", 3700, 3701, "Hello")])
        XCTAssertEqual(text, "[01:05] Me: Hi\n[1:01:40] Them: Hello")
        XCTAssertEqual(TranscriptFormatter.text([rec("spk2", 0, 1, "Yo")], timestamps: false), "Speaker 2: Yo")
    }

    func testSpeakerDisplayNames() {
        XCTAssertEqual(Speaker.displayName("me"), "Me")
        XCTAssertEqual(Speaker.displayName("them"), "Them")
        XCTAssertEqual(Speaker.displayName("spk3"), "Speaker 3")
        XCTAssertEqual(Speaker.displayName("Dana"), "Dana")
    }

    func testMarkdownRender() {
        let meeting = Meeting(title: "Pricing sync", startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 1800))
        let md = MeetingMarkdown.render(
            meeting: meeting,
            attendees: [Attendee(meetingId: 1, name: "Dana", email: "dana@acme.com")],
            rawNotes: "- raw",
            enhancedNotes: "# Summary\nGood call",
            segments: [rec("me", 0, 1, "Hi")]
        )
        XCTAssertTrue(md.hasPrefix("# Pricing sync\n"))
        XCTAssertTrue(md.contains("**Duration:** 30 min"))
        XCTAssertTrue(md.contains("Dana <dana@acme.com>"))
        XCTAssertTrue(md.contains("## Notes\n\n## Summary"))
        XCTAssertTrue(md.contains("## My notes\n\n- raw"))
        XCTAssertTrue(md.contains("**Me** [00:00]: Hi"))
    }
}

final class LiveChunkerTests: XCTestCase {
    func testCutsAtQuietPointAndKeepsTimeline() {
        var chunker = LiveChunker(minChunk: 8, cutSearch: 3)
        let rate = LiveChunker.sampleRate
        // 10 s of tone with a silent gap at 6.5–7.0 s.
        var samples = (0..<(10 * rate)).map { i in Float(sin(Double(i) * 0.05)) * 0.5 }
        for i in Int(6.5 * Double(rate))..<(7 * rate) { samples[i] = 0 }

        var chunks = chunker.append(Array(samples[..<(5 * rate)]))
        XCTAssertTrue(chunks.isEmpty)
        XCTAssertEqual(chunker.pending, 5, accuracy: 0.001)

        chunks = chunker.append(Array(samples[(5 * rate)...]))
        XCTAssertEqual(chunks.count, 1)
        let first = chunks[0]
        XCTAssertEqual(first.start, 0)
        // Cut lands inside the silent gap.
        XCTAssertGreaterThan(first.duration, 6.5)
        XCTAssertLessThan(first.duration, 7.0)

        let rest = chunker.flush()
        XCTAssertNotNil(rest)
        XCTAssertEqual(rest!.start, first.duration, accuracy: 0.001)
        XCTAssertEqual(first.duration + rest!.duration, 10, accuracy: 0.001)
        XCTAssertNil(chunker.flush())
    }

    func testLargeAppendSplitsIntoBoundedPieces() {
        var chunker = LiveChunker(minChunk: 8, cutSearch: 3)
        let loud = [Float](repeating: 0.5, count: 25 * LiveChunker.sampleRate)
        let chunks = chunker.append(loud)
        XCTAssertGreaterThanOrEqual(chunks.count, 3)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.duration, 8.0001)
            XCTAssertGreaterThanOrEqual(chunk.duration, 4.9999)
        }
        XCTAssertLessThan(chunker.pending, 8)
        // Pieces are contiguous.
        for (a, b) in zip(chunks, chunks.dropFirst()) {
            XCTAssertEqual(a.start + a.duration, b.start, accuracy: 0.0001)
        }
    }

    func testRelativeEnergies() {
        let rate = Double(LiveChunker.sampleRate)
        var samples = [Float](repeating: 0.1, count: Int(3 * rate))
        for i in Int(2 * rate)..<Int(3 * rate) { samples[i] = 0.4 }
        let segs = [
            TranscriptSegment(speaker: "me", start: 0, end: 1, text: "a"),
            TranscriptSegment(speaker: "me", start: 1, end: 2, text: "b"),
            TranscriptSegment(speaker: "me", start: 2, end: 3, text: "c")
        ]
        let energies = LiveChunker.relativeEnergies(samples: samples, segments: segs)
        XCTAssertEqual(energies[0], 1, accuracy: 0.01)
        XCTAssertEqual(energies[2], 4, accuracy: 0.01)
        XCTAssertEqual(LiveChunker.relativeEnergies(samples: [], segments: segs), [1, 1, 1])
    }
}
