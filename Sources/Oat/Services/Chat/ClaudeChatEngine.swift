import Foundation
import OatCore

/// Streaming Ask AI via Claude. Only the question, earlier turns and the
/// retrieved meeting excerpts are sent, never audio.
struct ClaudeChatEngine: ChatEngine {
    var client: ClaudeClient

    func ask(
        _ question: String,
        context: String,
        history: [ChatMessage]
    ) async throws -> AsyncThrowingStream<String, Error> {
        try await client.stream(system: ChatPrompt.system(context: context),
                                messages: Self.messages(question: question, history: history),
                                maxTokens: 8_000)
    }

    /// The API wants alternating turns starting with the user: drop empty and
    /// leading assistant turns, and merge consecutive turns of the same role.
    static func messages(question: String, history: [ChatMessage]) -> [ClaudeClient.Message] {
        var result: [ClaudeClient.Message] = []
        let turns = history.map { ClaudeClient.Message(role: $0.role, content: $0.content) }
            + [ClaudeClient.Message(role: "user", content: question)]
        for turn in turns where !turn.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if result.isEmpty && turn.role != "user" { continue }
            if let last = result.last, last.role == turn.role {
                result[result.count - 1].content += "\n\n" + turn.content
            } else {
                result.append(turn)
            }
        }
        return result
    }
}
