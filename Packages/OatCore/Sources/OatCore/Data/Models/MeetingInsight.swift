import Foundation
import GRDB

/// An action item pulled out of a meeting's notes.
public struct ActionItem: Codable, Hashable, Sendable {
    public var text: String
    public var owner: String?
    public var done: Bool

    public init(text: String, owner: String? = nil, done: Bool = false) {
        self.text = text
        self.owner = owner
        self.done = done
    }
}

/// Analysis computed after each meeting: talk time, sentiment, action items, topics.
public struct MeetingInsight: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public var meetingId: Int64
    public var talkSecondsMe: Double
    public var talkSecondsThem: Double
    public var wordsMe: Int
    public var wordsThem: Int
    /// -1 (negative) … +1 (positive).
    public var sentiment: Double
    public var sentimentLabel: String
    public var actionItemsJSON: String
    public var openActionItems: Int
    public var topicsJSON: String
    public var computedAt: Date

    public static let databaseTableName = "meetingInsight"

    public init(
        meetingId: Int64,
        talkSecondsMe: Double,
        talkSecondsThem: Double,
        wordsMe: Int,
        wordsThem: Int,
        sentiment: Double,
        sentimentLabel: String,
        actionItems: [ActionItem],
        topics: [String],
        computedAt: Date = Date()
    ) {
        self.meetingId = meetingId
        self.talkSecondsMe = talkSecondsMe
        self.talkSecondsThem = talkSecondsThem
        self.wordsMe = wordsMe
        self.wordsThem = wordsThem
        self.sentiment = sentiment
        self.sentimentLabel = sentimentLabel
        self.actionItemsJSON = Self.encode(actionItems)
        self.openActionItems = actionItems.filter { !$0.done }.count
        self.topicsJSON = Self.encode(topics)
        self.computedAt = computedAt
    }

    public var actionItems: [ActionItem] {
        (try? JSONDecoder().decode([ActionItem].self, from: Data(actionItemsJSON.utf8))) ?? []
    }

    public var topics: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(topicsJSON.utf8))) ?? []
    }

    /// Share of speaking time that was "me", 0…1, or nil with no speech.
    public var talkRatioMe: Double? {
        let total = talkSecondsMe + talkSecondsThem
        return total > 0 ? talkSecondsMe / total : nil
    }

    private static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}
