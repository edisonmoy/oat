import Foundation
import OatCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device note enhancement via Apple's Foundation Models framework, for
/// people who want nothing to leave the Mac. Requires macOS 26 + Apple
/// Intelligence; otherwise it throws `.unavailable`.
struct AppleNoteEngine: NoteEnhancer {
    func enhance(rawNotes: String, transcript: String, template: Template?) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            let prompt = NotePrompt.build(rawNotes: rawNotes, transcript: transcript, template: template)
            let session = LanguageModelSession(instructions: prompt.system)
            let response = try await session.respond(to: prompt.user)
            return response.content
        }
        #endif
        throw NoteEngineError.unavailable
    }
}

/// Picks the note engine from the user's settings: Claude (default) or
/// on-device. Only text is ever sent to Claude, never audio.
enum NoteEngineFactory {
    static func make(provider: EnhancementProvider, secrets: OatSecrets, model: String) -> any NoteEnhancer {
        switch provider {
        case .local:
            return AppleNoteEngine()
        case .cloud:
            return ClaudeEnhancer(client: ClaudeClient(apiKey: secrets.anthropicKey ?? "", model: model))
        }
    }
}
