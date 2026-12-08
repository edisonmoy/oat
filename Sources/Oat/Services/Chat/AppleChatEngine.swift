import Foundation
import OatCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device streaming Ask-AI via Apple Foundation Models (macOS 26+).
struct AppleChatEngine: ChatEngine {
    func ask(
        _ question: String,
        context: String,
        history: [ChatMessage]
    ) async throws -> AsyncThrowingStream<String, Error> {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            let session = LanguageModelSession(instructions: ChatPrompt.system(context: context))
            let stream = session.streamResponse(to: question)
            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        // Each element is the whole answer so far: yield only what's new.
                        var previous = ""
                        for try await partial in stream {
                            let text = partial.content
                            if text.hasPrefix(previous) {
                                continuation.yield(String(text.dropFirst(previous.count)))
                            } else {
                                continuation.yield(text)
                            }
                            previous = text
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
        }
        #endif
        throw NoteEngineError.unavailable
    }
}
