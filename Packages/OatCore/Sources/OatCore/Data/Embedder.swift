import Foundation

/// Produces vector embeddings for semantic search. Kept on-device: the app uses
/// the Natural Language framework's `NLEmbedding`.
public protocol Embedder: Sendable {
    func embed(_ text: String) -> [Float]
}

/// Returns no vectors, which turns semantic search off. Used where no
/// embedding model is available (Linux, unsupported locales).
public struct UnimplementedEmbedder: Embedder {
    public init() {}
    public func embed(_ text: String) -> [Float] { [] }
}
