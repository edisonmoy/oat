import Foundation
import GRDB

/// A `template` shapes enhanced notes. A `recipe` is a saved Ask-AI prompt
/// ("Write a follow-up email", "List objections") run against a meeting.
public enum TemplateKind: String, Codable, Sendable, CaseIterable {
    case template
    case recipe
}

public struct Template: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public var id: Int64?
    public var name: String
    public var systemPrompt: String
    public var outputSchema: String?
    public var kind: String
    public var isBuiltIn: Bool

    public static let databaseTableName = "template"

    public init(
        id: Int64? = nil,
        name: String,
        systemPrompt: String,
        outputSchema: String? = nil,
        kind: TemplateKind = .template,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.systemPrompt = systemPrompt
        self.outputSchema = outputSchema
        self.kind = kind.rawValue
        self.isBuiltIn = isBuiltIn
    }

    public var templateKind: TemplateKind { TemplateKind(rawValue: kind) ?? .template }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
