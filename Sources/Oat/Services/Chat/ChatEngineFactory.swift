import Foundation
import OatCore

enum ChatEngineFactory {
    static func make(provider: EnhancementProvider, secrets: OatSecrets, model: String) -> any ChatEngine {
        switch provider {
        case .local:
            return AppleChatEngine()
        case .cloud:
            return ClaudeChatEngine(client: ClaudeClient(apiKey: secrets.anthropicKey ?? "", model: model))
        }
    }
}
