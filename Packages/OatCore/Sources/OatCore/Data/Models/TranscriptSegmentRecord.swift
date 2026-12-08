import Foundation
import GRDB

/// Who said a transcript line. `me` is the mic channel, `them` the system
/// audio. Diarized speakers in the system channel are `spk1`, `spk2`, ….
public enum Speaker {
    public static let me = "me"
    public static let them = "them"

    public static func displayName(_ speaker: String) -> String {
        switch speaker {
        case me: return "Me"
        case them: return "Them"
        default:
            if speaker.hasPrefix("spk"), let n = Int(speaker.dropFirst(3)) { return "Speaker \(n)" }
            return speaker
        }
    }
}

public struct TranscriptSegmentRecord: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var meetingId: Int64
    public var speaker: String
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var text: String

    public static let databaseTableName = "transcriptSegment"

    public init(id: Int64? = nil, meetingId: Int64, speaker: String,
                startTime: TimeInterval, endTime: TimeInterval, text: String) {
        self.id = id
        self.meetingId = meetingId
        self.speaker = speaker
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
