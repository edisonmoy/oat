import Foundation

/// One rendered line of dialogue: consecutive segments from one speaker.
public struct DialogueLine: Codable, Hashable, Sendable {
    public var speaker: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
}

/// Turns stored segments into readable dialogue.
public enum TranscriptFormatter {
    /// A pause this long inside one speaker's run starts a new line.
    public static let gapBreak: TimeInterval = 2
    /// Lines are also capped at this length so continuous speech stays readable.
    public static let maxLine: TimeInterval = 30

    public static func lines(_ segments: [TranscriptSegmentRecord]) -> [DialogueLine] {
        lines(segments.map { TranscriptSegment(speaker: $0.speaker, start: $0.startTime, end: $0.endTime, text: $0.text) })
    }

    public static func lines(_ segments: [TranscriptSegment]) -> [DialogueLine] {
        var result: [DialogueLine] = []
        for seg in segments.sorted(by: { $0.start < $1.start }) {
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if var last = result.last,
               last.speaker == seg.speaker,
               seg.start - last.end <= gapBreak,
               seg.end - last.start <= maxLine {
                last.text += " " + text
                last.end = max(last.end, seg.end)
                result[result.count - 1] = last
            } else {
                result.append(DialogueLine(speaker: seg.speaker, start: seg.start, end: seg.end, text: text))
            }
        }
        return result
    }

    /// `[mm:ss] Me: …` lines, the format agents and the note engine read.
    public static func text(_ segments: [TranscriptSegmentRecord], timestamps: Bool = true) -> String {
        lines(segments).map { line in
            let who = Speaker.displayName(line.speaker)
            return timestamps ? "[\(timestamp(line.start))] \(who): \(line.text)" : "\(who): \(line.text)"
        }.joined(separator: "\n")
    }

    /// `m:ss` under an hour, `h:mm:ss` after.
    public static func timestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Renders a meeting as Markdown for export, integrations and share links.
public enum MeetingMarkdown {
    public static func render(
        meeting: Meeting,
        attendees: [Attendee],
        rawNotes: String,
        enhancedNotes: String?,
        segments: [TranscriptSegmentRecord],
        includeTranscript: Bool = true
    ) -> String {
        var out = "# \(meeting.title)\n\n"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone]
        var meta = ["**Date:** \(formatter.string(from: meeting.startedAt))"]
        if let duration = meeting.duration {
            meta.append("**Duration:** \(Int((duration / 60).rounded())) min")
        }
        if !attendees.isEmpty {
            let names = attendees.map { a in a.email.map { "\(a.name) <\($0)>" } ?? a.name }
            meta.append("**Attendees:** " + names.joined(separator: ", "))
        }
        out += meta.joined(separator: "  \n") + "\n\n"

        if let enhanced = enhancedNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !enhanced.isEmpty {
            out += "## Notes\n\n\(demoteHeadings(enhanced))\n\n"
        }
        let raw = rawNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            out += "## \(enhancedNotes == nil ? "Notes" : "My notes")\n\n\(raw)\n\n"
        }
        if includeTranscript, !segments.isEmpty {
            out += "## Transcript\n\n"
            out += TranscriptFormatter.lines(segments).map { line in
                "**\(Speaker.displayName(line.speaker))** [\(TranscriptFormatter.timestamp(line.start))]: \(line.text)"
            }.joined(separator: "\n\n")
            out += "\n"
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Pushes headings down one level so enhanced notes nest under "## Notes".
    static func demoteHeadings(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.hasPrefix("#") && line.drop(while: { $0 == "#" }).first == " " && !line.hasPrefix("######")
                ? "#" + line : String(line)
        }.joined(separator: "\n")
    }
}
