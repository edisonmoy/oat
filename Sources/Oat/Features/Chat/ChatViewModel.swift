import OatCore
import SwiftUI

@MainActor
final class ChatViewModel: ObservableObject {
    enum Scope {
        case meeting(Meeting)
        case folder(Folder)
        case global

        var kind: String {
            switch self {
            case .meeting: return ChatMessage.ScopeKind.meeting.rawValue
            case .folder: return ChatMessage.ScopeKind.folder.rawValue
            case .global: return ChatMessage.ScopeKind.global.rawValue
            }
        }

        var id: Int64? {
            switch self {
            case .meeting(let m): return m.id
            case .folder(let f): return f.id
            case .global: return nil
            }
        }

        var semanticScope: SemanticScope {
            switch self {
            case .meeting(let m): return .meeting(m.id ?? 0)
            case .folder(let f): return .folder(f.id ?? 0)
            case .global: return .global
            }
        }
    }

    @Published var messages: [ChatMessage] = []
    @Published var isStreaming = false
    @Published var streamingContent = ""
    @Published var error: String?
    @Published private(set) var recipes: [Template] = []

    let scope: Scope
    private let env: AppEnvironment
    private var streamTask: Task<Void, Never>?

    /// One meeting's notes and full transcript fit comfortably in Claude's context.
    static let meetingContextLimit = 200_000

    init(scope: Scope, env: AppEnvironment) {
        self.scope = scope
        self.env = env
        messages = (try? env.chatRepository.messages(scopeKind: scope.kind, scopeId: scope.id)) ?? []
        recipes = (try? env.templateRepository.all(kind: .recipe)) ?? []
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }

        let history = messages
        let userMessage = ChatMessage(scopeKind: scope.kind, scopeId: scope.id,
                                      role: ChatMessage.Role.user.rawValue, content: trimmed, createdAt: Date())
        if let saved = try? env.chatRepository.insert(userMessage) { messages.append(saved) }

        isStreaming = true
        streamingContent = ""
        error = nil
        let engine = env.chatEngine()
        let context = buildContext(for: trimmed)

        streamTask = Task {
            do {
                let stream = try await engine.ask(trimmed, context: context, history: history)
                for try await token in stream {
                    try Task.checkCancellation()
                    streamingContent += token
                }
                finishStreaming()
            } catch is CancellationError {
                finishStreaming()
            } catch {
                self.error = MeetingProcessor.describe(error)
                finishStreaming()
            }
        }
    }

    /// Runs a saved recipe ("Follow-up email", "Coach me", …).
    func run(_ recipe: Template) {
        send(recipe.systemPrompt)
    }

    func stopStream() {
        streamTask?.cancel()
        streamTask = nil
    }

    func clear() {
        stopStream()
        try? env.chatRepository.deleteAll(scopeKind: scope.kind, scopeId: scope.id)
        messages = []
    }

    /// Saves whatever was streamed (even a partial answer) as the reply.
    private func finishStreaming() {
        let text = streamingContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let reply = ChatMessage(scopeKind: scope.kind, scopeId: scope.id,
                                    role: ChatMessage.Role.assistant.rawValue, content: text, createdAt: Date())
            if let saved = try? env.chatRepository.insert(reply) { messages.append(saved) }
        }
        streamingContent = ""
        isStreaming = false
        streamTask = nil
    }

    /// A single meeting sends its whole write-up; wider scopes send the most
    /// relevant excerpts from semantic search.
    private func buildContext(for question: String) -> String {
        if case .meeting(let meeting) = scope, let id = meeting.id {
            let attendees = (try? env.attendeeRepository.forMeeting(id)) ?? []
            let raw = (try? env.noteRepository.note(for: id, kind: .raw))?.contentMarkdown ?? ""
            let enhanced = (try? env.noteRepository.enhancedNote(for: id))?.contentMarkdown
            let segments = (try? env.transcriptRepository.forMeeting(id)) ?? []
            let current = (try? env.meetingRepository.find(id)) ?? meeting
            let text = MeetingMarkdown.render(meeting: current, attendees: attendees, rawNotes: raw,
                                              enhancedNotes: enhanced, segments: segments)
            return String(text.prefix(Self.meetingContextLimit))
        }
        let matches = (try? env.semanticSearchRepository.search(question, in: scope.semanticScope, topK: 24)) ?? []
        return ContextBuilder(maxContextChars: 40_000).buildContext(query: question, chunks: matches, meetings: env.meetings)
    }
}
