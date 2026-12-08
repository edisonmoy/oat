import Foundation
import OatCore

protocol ChatEngine: Sendable {
    /// Streams an answer to `question`. `history` holds the earlier turns,
    /// not including `question` itself.
    func ask(
        _ question: String,
        context: String,
        history: [ChatMessage]
    ) async throws -> AsyncThrowingStream<String, Error>
}

enum ChatPrompt {
    static func system(context: String) -> String {
        var system = """
        You are a meeting-notes assistant. Answer using the meeting excerpts below. \
        Name the meeting when you quote it. If the answer isn't in the excerpts, say so \
        plainly rather than guessing.
        """
        if !context.isEmpty { system += "\n\nMeeting excerpts:\n" + context }
        return system
    }
}
