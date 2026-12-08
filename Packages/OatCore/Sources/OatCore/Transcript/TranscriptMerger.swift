import Foundation

/// A piece of transcribed speech from one channel, before it's saved.
public struct TranscriptSegment: Hashable, Sendable {
    public var speaker: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    /// Loudness of this segment relative to its channel's median (1 = typical).
    /// Used to decide which channel an echoed utterance really belongs to.
    /// nil when unknown; ties then go to the mic.
    public var relativeEnergy: Float?

    public init(speaker: String, start: TimeInterval, end: TimeInterval, text: String, relativeEnergy: Float? = nil) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
        self.relativeEnergy = relativeEnergy
    }
}

/// Merges the mic ("me") and system ("them") channels into one transcript.
///
/// Two problems show up on real calls:
///
/// * **Echo.** On speakers, the mic hears the other side; some meeting apps
///   also play your own voice back into the system mix. The same words then
///   appear on both channels. When a mic and a system segment overlap in time
///   (with slack) and most of the shorter one's words appear in the other, we
///   keep only the copy on the channel where it was relatively loudest.
/// * **Clock drift.** The two captures run on separate clocks, and over a long
///   call one can drift by seconds or even minutes. Confident text matches
///   between channels ("anchors") measure the local offset; when there are
///   enough of them, system timestamps are shifted by the median nearby offset
///   before echo checks and interleaving.
///
/// Approach adapted from the lessons in coreyloftus/meeting-scribe.
public struct TranscriptMerger: Sendable {
    public struct Options: Sendable {
        /// Time slack when deciding whether two segments could be the same utterance.
        public var echoSlack: TimeInterval = 5
        /// Fewer distinct words than this and a segment is never treated as an echo.
        public var echoMinWords = 3
        /// Share of the shorter segment's words that must appear in the other.
        public var echoSimilarity = 0.6
        /// Stricter bar for anchors used to measure clock drift.
        public var anchorSimilarity = 0.75
        public var anchorMinWords = 5
        /// Anchors on each side of a point used for the local median offset.
        public var anchorWindow = 4
        /// Share of system segments that must be anchored before realigning.
        public var anchorCoverage = 0.25
        /// And at least this many anchors, so one repeated sentence can't
        /// shift a whole transcript.
        public var anchorMinCount = 3

        public init() {}
    }

    public struct Result: Sendable {
        public var segments: [TranscriptSegment]
        public var droppedEchoes: Int
        /// Largest shift applied to the system channel, in seconds.
        public var maxRealignment: TimeInterval
        /// Things that make the transcript less trustworthy than it looks.
        public var warnings: [String]
    }

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    // One pass in documented stages (drift anchors, realign, echo removal, interleave).
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    public func merge(mic: [TranscriptSegment], system: [TranscriptSegment]) -> Result {
        let mic = mic.sorted { $0.start < $1.start }
        var system = system.sorted { $0.start < $1.start }
        var warnings: [String] = []

        guard !mic.isEmpty, !system.isEmpty else {
            if mic.isEmpty, !system.isEmpty {
                warnings.append("Your microphone produced no speech, so every line is labeled Them.")
            } else if system.isEmpty, !mic.isEmpty {
                warnings.append("System audio produced no speech, so every line is labeled Me. "
                                + "If others spoke, check the Screen & System Audio Recording permission.")
            }
            return Result(segments: mic + system, droppedEchoes: 0, maxRealignment: 0, warnings: warnings)
        }

        let micWords = mic.map { Self.wordSet($0.text) }
        let sysWords = system.map { Self.wordSet($0.text) }

        // 1. Measure and correct clock drift.
        let anchors = anchorOffsets(mic: mic, system: system, micWords: micWords, sysWords: sysWords)
        var maxRealign: TimeInterval = 0
        if anchors.count >= options.anchorMinCount, Double(anchors.count) >= options.anchorCoverage * Double(system.count) {
            for j in system.indices {
                let offset = localOffset(at: system[j].start, anchors: anchors)
                maxRealign = max(maxRealign, abs(offset))
                system[j].start -= offset
                system[j].end -= offset
            }
            system.sort { $0.start < $1.start }
        }
        // Re-derive word sets in case sorting changed order.
        let sysWordsAligned = system.map { Self.wordSet($0.text) }

        // 2. Drop echoes.
        var dropMic = Set<Int>()
        var dropSys = Set<Int>()
        for (j, b) in system.enumerated() {
            for (i, a) in mic.enumerated() {
                if a.start > b.end + options.echoSlack { break }
                if a.end < b.start - options.echoSlack { continue }
                let overlap = containment(micWords[i], sysWordsAligned[j], minWords: options.echoMinWords)
                guard overlap >= options.echoSimilarity else {
                    continue
                }
                let micEnergy = a.relativeEnergy ?? 1
                let sysEnergy = b.relativeEnergy ?? 1
                if micEnergy >= sysEnergy {
                    dropSys.insert(j)
                } else {
                    dropMic.insert(i)
                }
            }
        }

        let kept = mic.enumerated().filter { !dropMic.contains($0.offset) }.map(\.element)
            + system.enumerated().filter { !dropSys.contains($0.offset) }.map(\.element)
        let dropped = dropMic.count + dropSys.count
        if dropped > 0 {
            warnings.append("Removed \(dropped) echoed segment\(dropped == 1 ? "" : "s") heard on both channels. "
                            + "Speaker labels may be imperfect where the echo was strong.")
        }
        if maxRealign > 10 {
            warnings.append("System audio drifted up to \(Int(maxRealign)) s from the mic; "
                            + "timestamps were realigned using matching text.")
        }
        return Result(
            segments: kept.sorted { ($0.start, $0.speaker) < ($1.start, $1.speaker) },
            droppedEchoes: dropped,
            maxRealignment: maxRealign,
            warnings: warnings
        )
    }

    // MARK: - Anchors

    /// (systemStart, offset) pairs, time-ordered; offset = systemStart − micStart.
    private func anchorOffsets(
        mic: [TranscriptSegment], system: [TranscriptSegment],
        micWords: [Set<String>], sysWords: [Set<String>]
    ) -> [(time: TimeInterval, offset: TimeInterval)] {
        var anchors: [(time: TimeInterval, offset: TimeInterval)] = []
        for (j, b) in system.enumerated() where sysWords[j].count >= options.anchorMinWords {
            var bestIndex = -1
            var best = 0.0
            for i in mic.indices {
                let sim = containment(micWords[i], sysWords[j], minWords: options.anchorMinWords)
                if sim > best {
                    best = sim
                    bestIndex = i
                }
            }
            if bestIndex >= 0, best >= options.anchorSimilarity {
                anchors.append((b.start, b.start - mic[bestIndex].start))
            }
        }
        return anchors.sorted { $0.time < $1.time }
    }

    /// Median offset of the anchors around `time`: robust to the occasional
    /// false anchor (a phrase genuinely repeated elsewhere in the call).
    private func localOffset(at time: TimeInterval, anchors: [(time: TimeInterval, offset: TimeInterval)]) -> TimeInterval {
        let k = anchors.firstIndex { $0.time >= time } ?? anchors.count
        let lo = max(0, k - options.anchorWindow)
        let hi = min(anchors.count, k + options.anchorWindow + 1)
        let window = anchors[lo..<hi].map(\.offset).sorted()
        return window.isEmpty ? 0 : window[window.count / 2]
    }

    // MARK: - Text similarity

    static func wordSet(_ text: String) -> Set<String> {
        var words = Set<String>()
        var current = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "'" {
                current.append(ch)
            } else if !current.isEmpty {
                words.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { words.insert(current) }
        return words
    }

    /// Share of the shorter set's words found in the other. Containment rather
    /// than symmetric similarity because each channel splits segments at
    /// different points.
    private func containment(_ a: Set<String>, _ b: Set<String>, minWords: Int) -> Double {
        let shorter = min(a.count, b.count)
        guard shorter >= minWords else { return 0 }
        return Double(a.intersection(b).count) / Double(shorter)
    }
}

/// Removes text speech models invent over silence or noise.
public enum HallucinationFilter {
    /// Placeholder tokens some models emit for non-speech.
    static let nonSpeech: Set<String> = [
        "[blank_audio]", "[silence]", "[music]", "[noise]", "(silence)", "[inaudible]", "(music)", "[applause]", "[laughter]"
    ]

    public static func clean(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        for seg in segments {
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            if text.isEmpty || nonSpeech.contains(lower) { continue }
            // Whole segment is a single bracketed tag, e.g. "[ Silence ]".
            if (lower.hasPrefix("[") && lower.hasSuffix("]")) || (lower.hasPrefix("(") && lower.hasSuffix(")")) {
                continue
            }
            // The same line back-to-back from the same speaker is a decoder
            // loop: keep the first occurrence only.
            if let last = result.last, last.speaker == seg.speaker, last.text.lowercased() == lower {
                continue
            }
            var copy = seg
            copy.text = text
            result.append(copy)
        }
        return result
    }
}
