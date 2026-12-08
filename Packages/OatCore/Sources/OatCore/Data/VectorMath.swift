import Foundation

public enum VectorMath {
    /// Cosine similarity in [-1, 1]. Returns 0 for zero-length or mismatched vectors.
    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var magA: Float = 0
        var magB: Float = 0
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for i in 0..<pa.count {
                    dot += pa[i] * pb[i]
                    magA += pa[i] * pa[i]
                    magB += pb[i] * pb[i]
                }
            }
        }
        let denom = magA.squareRoot() * magB.squareRoot()
        return denom > 0 ? dot / denom : 0
    }

    /// Returns up to `k` candidates sorted by descending score.
    public static func topK(_ candidates: [(id: Int64, score: Float)], k: Int) -> [(id: Int64, score: Float)] {
        Array(candidates.sorted { $0.score > $1.score }.prefix(k))
    }
}
