import Foundation

/// Computes `MeetingInsight` from a meeting's transcript and notes, on device
/// and without a model:
///
/// * **Talk time and words** per side, from the Me/Them channels.
/// * **Sentiment**, a lexicon score from -1 to +1 over the transcript (or the
///   notes when there is no transcript). It's a coarse signal meant for
///   filtering ("calls that went badly"), not a judgment of any one line.
/// * **Action items**, from checklist lines and the bullets under an
///   "Action items" / "Next steps" / "Follow-ups" heading in the notes.
/// * **Topics**, the most frequent meaningful words and two-word phrases.
public enum InsightAnalyzer {
    public static func analyze(
        meetingId: Int64,
        segments: [TranscriptSegmentRecord],
        rawNotes: String,
        enhancedNotes: String?,
        now: Date = Date()
    ) -> MeetingInsight {
        var talkMe: Double = 0, talkThem: Double = 0
        var wordsMe = 0, wordsThem = 0
        for seg in segments {
            let duration = max(0, seg.endTime - seg.startTime)
            let words = tokens(seg.text).count
            if seg.speaker == Speaker.me {
                talkMe += duration
                wordsMe += words
            } else {
                talkThem += duration
                wordsThem += words
            }
        }

        let notes = [enhancedNotes ?? "", rawNotes].joined(separator: "\n")
        let sentimentText = segments.isEmpty ? notes : segments.map(\.text).joined(separator: " ")
        let score = sentiment(of: sentimentText)
        let items = actionItems(in: enhancedNotes?.isEmpty == false ? enhancedNotes! : rawNotes)
        let topicText = segments.map(\.text).joined(separator: " ") + " " + notes

        return MeetingInsight(
            meetingId: meetingId,
            talkSecondsMe: talkMe,
            talkSecondsThem: talkThem,
            wordsMe: wordsMe,
            wordsThem: wordsThem,
            sentiment: score,
            sentimentLabel: label(for: score),
            actionItems: items,
            topics: topics(in: topicText),
            computedAt: now
        )
    }

    // MARK: - Sentiment

    public static func label(for score: Double) -> String {
        switch score {
        case ..<(-0.15): return "negative"
        case 0.15...: return "positive"
        default: return "neutral"
        }
    }

    /// Lexicon score in -1…+1 with simple negation ("not good" counts as negative).
    public static func sentiment(of text: String) -> Double {
        let words = tokens(text)
        guard !words.isEmpty else { return 0 }
        var total = 0.0
        var hits = 0
        for (i, word) in words.enumerated() {
            guard let value = lexicon[word] else { continue }
            let negated = (max(0, i - 3)..<i).contains { negators.contains(words[$0]) }
            total += negated ? -value * 0.8 : value
            hits += 1
        }
        guard hits > 0 else { return 0 }
        // Average per hit, damped when there are few hits so one word can't swing a call.
        let average = total / Double(hits)
        let confidence = min(1, Double(hits) / 8)
        return max(-1, min(1, average * confidence))
    }

    static let negators: Set<String> = [
        "not", "no", "never", "don't", "doesn't", "didn't", "isn't", "wasn't", "aren't", "won't",
        "can't", "cannot", "hardly", "without"
    ]

    static let lexicon: [String: Double] = {
        var map: [String: Double] = [:]
        let positive = ["great": 0.8, "good": 0.5, "excellent": 0.9, "awesome": 0.9, "love": 0.8, "excited": 0.8,
                        "happy": 0.7, "glad": 0.6, "perfect": 0.8, "amazing": 0.9, "fantastic": 0.9, "nice": 0.4,
                        "agree": 0.4, "agreed": 0.4, "helpful": 0.6, "progress": 0.4, "success": 0.7, "successful": 0.7,
                        "win": 0.6, "wins": 0.6, "impressed": 0.7, "thanks": 0.3, "thank": 0.3, "appreciate": 0.6,
                        "promising": 0.6, "smooth": 0.5, "solid": 0.4, "easy": 0.4, "clear": 0.3, "confident": 0.5,
                        "interested": 0.5, "valuable": 0.6, "works": 0.3, "working": 0.2, "approved": 0.6,
                        "ahead": 0.3, "better": 0.4, "best": 0.6, "fun": 0.5, "yes": 0.2, "absolutely": 0.5,
                        "definitely": 0.4, "resolved": 0.5, "fixed": 0.4, "shipped": 0.5, "launch": 0.2]
        let negative = ["bad": -0.6, "terrible": -0.9, "awful": -0.9, "hate": -0.8, "problem": -0.4, "problems": -0.4,
                        "issue": -0.3, "issues": -0.3, "concern": -0.4, "concerns": -0.4, "concerned": -0.5,
                        "worried": -0.6, "worry": -0.5, "frustrated": -0.7, "frustrating": -0.7, "angry": -0.8,
                        "upset": -0.7, "disappointed": -0.7, "disappointing": -0.7, "blocked": -0.5, "blocker": -0.5,
                        "blockers": -0.5, "delay": -0.4, "delayed": -0.5, "late": -0.3, "risk": -0.3, "risky": -0.4,
                        "broken": -0.6, "bug": -0.3, "bugs": -0.3, "fail": -0.6, "failed": -0.6, "failure": -0.7,
                        "expensive": -0.4, "difficult": -0.4, "hard": -0.2, "confusing": -0.5, "confused": -0.4,
                        "unfortunately": -0.5, "sorry": -0.2, "wrong": -0.5, "cancel": -0.5, "churn": -0.6,
                        "slow": -0.4, "stuck": -0.5, "unhappy": -0.7, "annoying": -0.6, "no": -0.1, "missed": -0.3,
                        "escalate": -0.4, "escalation": -0.5, "complaint": -0.6, "lost": -0.5]
        map.merge(positive) { $1 }
        map.merge(negative) { $1 }
        return map
    }()

    // MARK: - Action items

    static let actionHeadings = ["action item", "action items", "next step", "next steps", "follow-up",
                                 "follow-ups", "follow up", "follow ups", "todo", "to-do", "to do", "tasks"]

    /// Checklist lines anywhere, plus bullets under an action-item heading.
    public static func actionItems(in markdown: String) -> [ActionItem] {
        var items: [ActionItem] = []
        var underActionHeading = false
        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let isBoldLine = line.hasPrefix("**") && line.hasSuffix("**")
            let isLabel = line.hasSuffix(":") && !line.hasPrefix("-") && !line.hasPrefix("*")
            if line.hasPrefix("#") || isBoldLine || isLabel {
                let heading = line.trimmingCharacters(in: CharacterSet(charactersIn: "#*: ")).lowercased()
                underActionHeading = actionHeadings.contains { heading.hasPrefix($0) }
                continue
            }
            if let (text, done) = checkbox(line) {
                items.append(item(from: text, done: done))
            } else if underActionHeading, let text = bullet(line) {
                items.append(item(from: text, done: false))
            } else if line.isEmpty {
                continue
            } else if bullet(line) == nil {
                // A prose paragraph ends the list under a heading.
                underActionHeading = false
            }
        }
        // De-duplicate, keeping order.
        var seen = Set<String>()
        return items.filter { seen.insert($0.text.lowercased()).inserted }
    }

    private static func checkbox(_ line: String) -> (String, Bool)? {
        for marker in ["- [ ] ", "* [ ] ", "- [x] ", "* [x] ", "- [X] ", "* [X] "] where line.hasPrefix(marker) {
            let done = marker.contains("x") || marker.contains("X")
            return (String(line.dropFirst(marker.count)), done)
        }
        return nil
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        // "1. task" / "1) task"
        if let dot = line.firstIndex(where: { $0 == "." || $0 == ")" }),
           line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty {
            return String(line[line.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// "**Dana**: send the deck" / "Dana — send the deck" / "Send the deck (@Dana)".
    private static func item(from text: String, done: Bool) -> ActionItem {
        let clean = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        for separator in [": ", " — ", " - ", " – "] {
            if let range = clean.range(of: separator) {
                let owner = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let task = String(clean[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !owner.isEmpty, owner.split(separator: " ").count <= 3, !task.isEmpty,
                   owner.first?.isUppercase == true {
                    return ActionItem(text: task, owner: owner, done: done)
                }
            }
        }
        if let at = clean.range(of: "@") {
            let owner = clean[at.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
            if !owner.isEmpty {
                return ActionItem(text: clean, owner: String(owner), done: done)
            }
        }
        return ActionItem(text: clean, owner: nil, done: done)
    }

    // MARK: - Topics

    static let stopwords: Set<String> = Set("""
    a about above after again against all also am an and any are aren't as at be because been before being below \
    between both but by can can't cannot could couldn't did didn't do does doesn't doing don't down during each few \
    for from further get got gonna going had hadn't has hasn't have haven't having he he'd he'll he's her here here's \
    hers herself him himself his how how's i i'd i'll i'm i've if in into is isn't it it's its itself just kind know \
    let's like lot me maybe mean more most mustn't my myself need no nor not now of off oh ok okay on once one only \
    or other ought our ours ourselves out over own pretty probably really right said same say see shan't she she'd \
    she'll she's should shouldn't so some something such sure than that that's the their theirs them themselves then \
    there there's these they they'd they'll they're they've thing things think this those through to too uh um under \
    until up us very want was wasn't we we'd we'll we're we've well were weren't what what's when when's where \
    where's which while who who's whom why why's will with won't would wouldn't yeah yes you you'd you'll you're \
    you've your yours yourself yourselves go actually basically gonna kinda sort stuff way time also back make \
    much even still two three first last next new good great thanks thank going got come take look call today \
    tomorrow week work let get us
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    public static func topics(in text: String, limit: Int = 8) -> [String] {
        let words = tokens(text)
        var counts: [String: Int] = [:]
        for (i, word) in words.enumerated() where word.count >= 4 && !stopwords.contains(word) && !word.allSatisfy(\.isNumber) {
            counts[word, default: 0] += 1
            if i + 1 < words.count {
                let next = words[i + 1]
                if next.count >= 4, !stopwords.contains(next), !next.allSatisfy(\.isNumber) {
                    // Phrases count double: they say more than single words.
                    counts["\(word) \(next)", default: 0] += 2
                }
            }
        }
        let ranked = counts.filter { $0.value >= 2 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        var picked: [String] = []
        for (term, _) in ranked {
            // Skip a word already covered by a chosen phrase, and vice versa.
            if picked.contains(where: { $0.contains(term) || term.contains($0) }) { continue }
            picked.append(term)
            if picked.count == limit { break }
        }
        return picked
    }

    static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "'" {
                current.append(ch)
            } else if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
