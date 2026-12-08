import Foundation

/// Cuts a growing stream of 16 kHz mono audio into pieces for live
/// transcription while the meeting is still going.
///
/// Every piece ends at the quietest moment of its last few seconds, so words
/// are rarely split in half. Each piece carries its start time in the
/// recording, so live segments line up with the final transcript.
public struct LiveChunker: Sendable {
    public struct Chunk: Sendable {
        /// Seconds from the start of the recording.
        public var start: TimeInterval
        public var samples: [Float]
        public var duration: TimeInterval { Double(samples.count) / Double(LiveChunker.sampleRate) }
    }

    public static let sampleRate = 16_000

    /// Emit a piece once this much audio is waiting. Pieces are at most this long.
    public var minChunk: TimeInterval
    /// Look for the quietest point in the last this-many seconds before `minChunk`.
    public var cutSearch: TimeInterval

    private var buffer: [Float] = []
    private var bufferStart: TimeInterval = 0

    public init(minChunk: TimeInterval = 8, cutSearch: TimeInterval = 3) {
        self.minChunk = minChunk
        self.cutSearch = max(0, min(cutSearch, minChunk))
    }

    /// Seconds of audio waiting to be cut.
    public var pending: TimeInterval { Double(buffer.count) / Double(Self.sampleRate) }

    /// Adds audio and returns any pieces that are ready.
    public mutating func append(_ samples: [Float]) -> [Chunk] {
        buffer.append(contentsOf: samples)
        var chunks: [Chunk] = []
        while pending >= minChunk {
            let cut = cutPoint()
            let piece = Array(buffer[..<cut])
            chunks.append(Chunk(start: bufferStart, samples: piece))
            buffer.removeFirst(cut)
            bufferStart += Double(cut) / Double(Self.sampleRate)
        }
        return chunks
    }

    /// Whatever is left, at the end of the recording.
    public mutating func flush() -> Chunk? {
        guard !buffer.isEmpty else { return nil }
        let chunk = Chunk(start: bufferStart, samples: buffer)
        bufferStart += chunk.duration
        buffer.removeAll()
        return chunk
    }

    /// Index to cut at: the centre of the quietest 100 ms window between
    /// `minChunk - cutSearch` and `minChunk` seconds in.
    private func cutPoint() -> Int {
        let rate = Self.sampleRate
        let limit = min(buffer.count, Int(minChunk * Double(rate)))
        let searchStart = max(0, limit - Int(cutSearch * Double(rate)))
        let window = rate / 10
        guard limit - searchStart > window else { return limit }

        var bestIndex = limit
        var bestEnergy = Float.greatestFiniteMagnitude
        var i = searchStart
        while i + window <= limit {
            var energy: Float = 0
            for j in i..<(i + window) { energy += buffer[j] * buffer[j] }
            if energy < bestEnergy {
                bestEnergy = energy
                bestIndex = i + window / 2
            }
            i += window / 2
        }
        return max(1, bestIndex)
    }

    /// Root-mean-square level of `samples`.
    public static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Each segment's loudness relative to the channel's median segment
    /// loudness. Relative because mic and system audio have unrelated gain:
    /// an echo is quiet *for its channel*.
    public static func relativeEnergies(samples: [Float], segments: [TranscriptSegment]) -> [Float] {
        let values: [Float] = segments.map { seg in
            let lo = max(0, min(samples.count, Int(seg.start * Double(sampleRate))))
            let hi = max(lo, min(samples.count, Int(seg.end * Double(sampleRate))))
            return rms(samples[lo..<hi])
        }
        let sorted = values.sorted()
        guard let median = sorted.isEmpty ? nil : sorted[sorted.count / 2], median > 0 else {
            return Array(repeating: 1, count: segments.count)
        }
        return values.map { $0 / median }
    }
}
