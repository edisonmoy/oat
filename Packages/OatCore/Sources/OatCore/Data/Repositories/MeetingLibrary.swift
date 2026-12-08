import Foundation
import GRDB

/// Filters for `MeetingLibrary.list`. Every field is optional and they combine with AND.
public struct MeetingFilter: Sendable, Equatable {
    public var from: Date?
    public var to: Date?
    public var folderId: Int64?
    /// Matches attendee name or email, case-insensitively, as a substring.
    public var attendee: String?
    /// Matches attendee email domain exactly, e.g. "acme.com".
    public var companyDomain: String?
    public var status: MeetingStatus?
    /// Only meetings whose insight sentiment is below this value.
    public var sentimentBelow: Double?
    /// Only meetings whose insight sentiment is above this value.
    public var sentimentAbove: Double?
    public var hasOpenActionItems: Bool?
    public var limit: Int
    public var offset: Int

    public init(
        from: Date? = nil, to: Date? = nil, folderId: Int64? = nil, attendee: String? = nil,
        companyDomain: String? = nil, status: MeetingStatus? = nil,
        sentimentBelow: Double? = nil, sentimentAbove: Double? = nil, hasOpenActionItems: Bool? = nil,
        limit: Int = 20, offset: Int = 0
    ) {
        self.from = from
        self.to = to
        self.folderId = folderId
        self.attendee = attendee
        self.companyDomain = companyDomain
        self.status = status
        self.sentimentBelow = sentimentBelow
        self.sentimentAbove = sentimentAbove
        self.hasOpenActionItems = hasOpenActionItems
        self.limit = limit
        self.offset = offset
    }
}

/// A meeting with the facts an agent or list view needs, without the heavy text.
public struct MeetingSummary: Codable, Hashable, Sendable {
    public var id: Int64
    public var uid: String?
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var durationSeconds: Double?
    public var status: String
    public var folder: String?
    public var sourceApp: String?
    public var attendees: [PersonRef]
    public var hasTranscript: Bool
    public var hasEnhancedNotes: Bool
    public var hasRecording: Bool
    public var sentiment: Double?
    public var openActionItems: Int?
}

public struct PersonRef: Codable, Hashable, Sendable {
    public var name: String
    public var email: String?

    public init(name: String, email: String?) {
        self.name = name
        self.email = email
    }
}

/// Everything about one meeting except the transcript, which can be long.
public struct MeetingDetail: Codable, Sendable {
    public var summary: MeetingSummary
    public var rawNotes: String
    public var enhancedNotes: String?
    public var template: String?
    public var insight: InsightSummary?
    public var outputs: [OutputRef]
}

public struct InsightSummary: Codable, Hashable, Sendable {
    public var talkTimeMeSeconds: Double
    public var talkTimeThemSeconds: Double
    public var talkRatioMe: Double?
    public var sentiment: Double
    public var sentimentLabel: String
    public var actionItems: [ActionItem]
    public var topics: [String]

    public init(_ insight: MeetingInsight) {
        talkTimeMeSeconds = insight.talkSecondsMe
        talkTimeThemSeconds = insight.talkSecondsThem
        talkRatioMe = insight.talkRatioMe
        sentiment = insight.sentiment
        sentimentLabel = insight.sentimentLabel
        actionItems = insight.actionItems
        topics = insight.topics
    }
}

public struct OutputRef: Codable, Hashable, Sendable {
    public var target: String
    public var status: String
    public var url: String?
    public var at: Date
}

/// Someone you've met with, keyed by email when known, else by name.
public struct Person: Codable, Hashable, Sendable, Identifiable {
    public var id: String { email ?? "name:\(name.lowercased())" }
    public var name: String
    public var email: String?
    public var company: String?
    public var meetingCount: Int
    public var lastMetAt: Date
}

/// An email domain you've met with, e.g. "acme.com".
public struct Company: Codable, Hashable, Sendable, Identifiable {
    public var id: String { domain }
    public var domain: String
    public var people: [String]
    public var meetingCount: Int
    public var lastMetAt: Date
}

/// Read-side queries shared by the MCP server, the cloud service and the app's
/// People & Companies view.
public struct MeetingLibrary: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    /// Free-mail domains that say nothing about the company someone works at.
    static let personalDomains: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "yahoo.com",
        "icloud.com", "me.com", "mac.com", "aol.com", "proton.me", "protonmail.com", "fastmail.com"
    ]

    public static func companyDomain(ofEmail email: String?) -> String? {
        guard let email, let at = email.lastIndex(of: "@") else { return nil }
        let domain = email[email.index(after: at)...].lowercased().trimmingCharacters(in: .whitespaces)
        guard !domain.isEmpty, !personalDomains.contains(domain) else { return nil }
        return domain
    }

    // MARK: - Lists

    public func list(_ filter: MeetingFilter = MeetingFilter()) throws -> [MeetingSummary] {
        try database.dbWriter.read { db in
            var clauses: [String] = []
            var args: [any DatabaseValueConvertible] = []
            if let from = filter.from { clauses.append("m.startedAt >= ?"); args.append(from) }
            if let to = filter.to { clauses.append("m.startedAt < ?"); args.append(to) }
            if let folderId = filter.folderId { clauses.append("m.folderId = ?"); args.append(folderId) }
            if let status = filter.status { clauses.append("m.status = ?"); args.append(status.rawValue) }
            if let who = filter.attendee?.lowercased(), !who.isEmpty {
                clauses.append("""
                    EXISTS (SELECT 1 FROM attendee a WHERE a.meetingId = m.id
                            AND (lower(a.name) LIKE ? OR lower(COALESCE(a.email, '')) LIKE ?))
                    """)
                args.append("%\(who)%")
                args.append("%\(who)%")
            }
            if let domain = filter.companyDomain?.lowercased(), !domain.isEmpty {
                clauses.append("EXISTS (SELECT 1 FROM attendee a WHERE a.meetingId = m.id AND lower(a.email) LIKE ?)")
                args.append("%@\(domain)")
            }
            if let below = filter.sentimentBelow { clauses.append("i.sentiment < ?"); args.append(below) }
            if let above = filter.sentimentAbove { clauses.append("i.sentiment > ?"); args.append(above) }
            if let open = filter.hasOpenActionItems {
                clauses.append(open ? "COALESCE(i.openActionItems, 0) > 0" : "COALESCE(i.openActionItems, 0) = 0")
            }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            args.append(max(1, min(filter.limit, 200)))
            args.append(max(0, filter.offset))
            let ids = try Int64.fetchAll(db, sql: """
                SELECT m.id FROM meeting m LEFT JOIN meetingInsight i ON i.meetingId = m.id
                \(whereSQL)
                ORDER BY m.startedAt DESC LIMIT ? OFFSET ?
                """, arguments: StatementArguments(args))
            return try summaries(db, ids: ids)
        }
    }

    public func summary(_ id: Int64) throws -> MeetingSummary? {
        try database.dbWriter.read { db in try summaries(db, ids: [id]).first }
    }

    public func detail(_ id: Int64) throws -> MeetingDetail? {
        try database.dbWriter.read { db in
            guard let summary = try summaries(db, ids: [id]).first,
                  let meeting = try Meeting.fetchOne(db, key: id) else { return nil }
            let notes = try Note.filter(Column("meetingId") == id).fetchAll(db)
            let raw = notes.first { $0.kind == Note.Kind.raw.rawValue }?.contentMarkdown ?? ""
            let enhanced = notes.first { $0.kind == Note.Kind.enhanced.rawValue }?.contentMarkdown
            let template = try meeting.templateId.flatMap { try Template.fetchOne(db, key: $0)?.name }
            let insight = try MeetingInsight.fetchOne(db, key: id).map(InsightSummary.init)
            let outputs = try OutputLog.filter(Column("meetingId") == id)
                .order(Column("createdAt").desc).fetchAll(db)
                .map { OutputRef(target: $0.target, status: $0.status, url: $0.url, at: $0.createdAt) }
            return MeetingDetail(summary: summary, rawNotes: raw, enhancedNotes: enhanced,
                                 template: template, insight: insight, outputs: outputs)
        }
    }

    // MARK: - People & companies

    public func people(matching query: String? = nil, limit: Int = 100) throws -> [Person] {
        try database.dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT a.name AS name, lower(a.email) AS email, m.id AS meetingId, m.startedAt AS startedAt
                FROM attendee a JOIN meeting m ON m.id = a.meetingId
                """)
            // swiftlint:disable:next large_tuple
            var byKey: [String: (name: String, email: String?, meetings: Set<Int64>, last: Date)] = [:]
            for row in rows {
                let name: String = row["name"]
                let email: String? = row["email"]
                let key = email ?? "name:\(name.lowercased())"
                let started: Date = row["startedAt"]
                var entry = byKey[key] ?? (name: name, email: email, meetings: [], last: started)
                entry.meetings.insert(row["meetingId"])
                if started >= entry.last {
                    entry.last = started
                    if !name.isEmpty { entry.name = name }
                }
                byKey[key] = entry
            }
            var people = byKey.values.map {
                Person(name: $0.name, email: $0.email, company: Self.companyDomain(ofEmail: $0.email),
                       meetingCount: $0.meetings.count, lastMetAt: $0.last)
            }
            if let query = query?.lowercased(), !query.isEmpty {
                people = people.filter {
                    $0.name.lowercased().contains(query) || ($0.email ?? "").contains(query)
                }
            }
            return Array(people.sorted {
                ($0.meetingCount, $0.lastMetAt) > ($1.meetingCount, $1.lastMetAt)
            }.prefix(limit))
        }
    }

    public func companies(limit: Int = 100) throws -> [Company] {
        let people = try people(limit: Int.max)
        let meetingsByDomain = try database.dbWriter.read { db -> [String: (Set<Int64>, Date)] in
            var result: [String: (Set<Int64>, Date)] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT lower(a.email) AS email, m.id AS meetingId, m.startedAt AS startedAt
                FROM attendee a JOIN meeting m ON m.id = a.meetingId WHERE a.email IS NOT NULL
                """) {
                guard let domain = Self.companyDomain(ofEmail: row["email"]) else { continue }
                let started: Date = row["startedAt"]
                var entry = result[domain] ?? ([], started)
                entry.0.insert(row["meetingId"])
                entry.1 = max(entry.1, started)
                result[domain] = entry
            }
            return result
        }
        let peopleByDomain = Dictionary(grouping: people.filter { $0.company != nil }, by: { $0.company! })
        let companies = meetingsByDomain.map { domain, value in
            Company(domain: domain,
                    people: (peopleByDomain[domain] ?? []).map(\.name).sorted(),
                    meetingCount: value.0.count,
                    lastMetAt: value.1)
        }
        return Array(companies.sorted { ($0.meetingCount, $0.lastMetAt) > ($1.meetingCount, $1.lastMetAt) }.prefix(limit))
    }

    // MARK: - Helpers

    private func summaries(_ db: Database, ids: [Int64]) throws -> [MeetingSummary] {
        guard !ids.isEmpty else { return [] }
        let meetings = try Meeting.filter(ids.contains(Column("id"))).fetchAll(db)
        let byId = Dictionary(uniqueKeysWithValues: meetings.compactMap { m in m.id.map { ($0, m) } })
        let folders = Dictionary(uniqueKeysWithValues: try Folder.fetchAll(db).compactMap { f in f.id.map { ($0, f.name) } })
        let attendeeRows = try Attendee.filter(ids.contains(Column("meetingId"))).order(Column("name")).fetchAll(db)
        let attendees = Dictionary(grouping: attendeeRows, by: \.meetingId)
        let withTranscript = Set(try Int64.fetchAll(db, sql:
            "SELECT DISTINCT meetingId FROM transcriptSegment WHERE meetingId IN (\(placeholders(ids.count)))",
            arguments: StatementArguments(ids)))
        let withEnhanced = Set(try Int64.fetchAll(db, sql:
            "SELECT meetingId FROM note WHERE kind = 'enhanced' AND length(contentMarkdown) > 0 "
                + "AND meetingId IN (\(placeholders(ids.count)))",
            arguments: StatementArguments(ids)))
        let withRecording = Set(try Int64.fetchAll(db, sql:
            "SELECT DISTINCT meetingId FROM recording WHERE meetingId IN (\(placeholders(ids.count)))",
            arguments: StatementArguments(ids)))
        let insights = Dictionary(uniqueKeysWithValues: try MeetingInsight.filter(ids.contains(Column("meetingId"))).fetchAll(db)
            .map { ($0.meetingId, $0) })

        return ids.compactMap { id in
            guard let m = byId[id] else { return nil }
            return MeetingSummary(
                id: id, uid: m.uid, title: m.title, startedAt: m.startedAt, endedAt: m.endedAt,
                durationSeconds: m.duration, status: m.status,
                folder: m.folderId.flatMap { folders[$0] }, sourceApp: m.sourceApp,
                attendees: (attendees[id] ?? []).map { PersonRef(name: $0.name, email: $0.email) },
                hasTranscript: withTranscript.contains(id),
                hasEnhancedNotes: withEnhanced.contains(id),
                hasRecording: withRecording.contains(id),
                sentiment: insights[id]?.sentiment,
                openActionItems: insights[id]?.openActionItems
            )
        }
    }

    private func placeholders(_ n: Int) -> String {
        Array(repeating: "?", count: n).joined(separator: ",")
    }
}
