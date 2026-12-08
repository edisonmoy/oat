import Foundation
import GRDB

public struct TemplateRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) { self.database = database }

    /// Every template and recipe, by name.
    public func all() throws -> [Template] {
        try database.dbWriter.read { db in
            try Template.order(Column("name")).fetchAll(db)
        }
    }

    public func all(kind: TemplateKind) throws -> [Template] {
        try database.dbWriter.read { db in
            try Template.filter(Column("kind") == kind.rawValue).order(Column("name")).fetchAll(db)
        }
    }

    public func find(_ id: Int64) throws -> Template? {
        try database.dbWriter.read { db in try Template.fetchOne(db, key: id) }
    }

    @discardableResult
    public func save(_ template: Template) throws -> Template {
        try database.dbWriter.write { db in
            var copy = template
            try copy.save(db)
            return copy
        }
    }

    public func delete(_ id: Int64) throws {
        try database.dbWriter.write { db in _ = try Template.deleteOne(db, key: id) }
    }

    /// Seeds the built-in templates and recipes. Safe to call on every launch:
    /// it only adds built-ins that are missing by name, so new ones reach
    /// existing users and ones the user edited are left alone.
    public func seedDefaultsIfEmpty() throws {
        try database.dbWriter.write { db in
            let existing = Set(try String.fetchAll(db, sql: "SELECT name FROM template"))
            for template in TemplateRepository.defaults + TemplateRepository.defaultRecipes
            where !existing.contains(template.name) {
                var copy = template
                try copy.insert(db)
            }
        }
    }

    public static let defaults: [Template] = [
        Template(
            name: "1:1",
            systemPrompt: """
            You are summarizing a 1:1 meeting. Using the user's rough notes and the \
            transcript, produce clean notes with these sections: Context, Discussion, \
            Decisions, Action items (with owners), and Follow-ups.
            """,
            isBuiltIn: true
        ),
        Template(
            name: "Standup",
            systemPrompt: """
            Summarize this standup. Produce concise per-person updates and a single \
            consolidated list of Blockers and Action items.
            """,
            isBuiltIn: true
        ),
        Template(
            name: "Customer discovery",
            systemPrompt: """
            Summarize this customer discovery call. Sections: Customer & context, \
            Pains, Current workflow, Desired outcomes, Objections, and Next steps.
            """,
            isBuiltIn: true
        ),
        Template(
            name: "Interview",
            systemPrompt: """
            Summarize this interview. Sections: Candidate, Strengths, Concerns, \
            Notable answers, and a Recommendation.
            """,
            isBuiltIn: true
        )
    ]

    /// Saved Ask-AI prompts, shown as one-click chips in Ask AI.
    public static let defaultRecipes: [Template] = [
        Template(
            name: "Follow-up email",
            systemPrompt: "Write a short, friendly follow-up email to the other attendees that recaps decisions "
                + "and next steps with owners. No preamble.",
            kind: .recipe,
            isBuiltIn: true
        ),
        Template(
            name: "Action items",
            systemPrompt: "List every action item from this meeting as a checklist: "
                + "'- [ ] owner: task (due date if mentioned)'. Only include things someone committed to.",
            kind: .recipe,
            isBuiltIn: true
        ),
        Template(
            name: "What did I miss?",
            systemPrompt: "Summarize the meeting in five bullets for someone who missed it. Lead with decisions.",
            kind: .recipe,
            isBuiltIn: true
        ),
        Template(
            name: "Objections & concerns",
            systemPrompt: "List every objection, concern or risk raised, who raised it, and how (or whether) it was addressed.",
            kind: .recipe,
            isBuiltIn: true
        ),
        Template(
            name: "Coach me",
            systemPrompt: "Act as a meeting coach. Based on my side of the transcript (Me), give three specific "
                + "things I did well and three I could improve, with quotes.",
            kind: .recipe,
            isBuiltIn: true
        )
    ]
}
