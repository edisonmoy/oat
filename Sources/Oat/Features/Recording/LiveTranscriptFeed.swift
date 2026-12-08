import Foundation
import OatCore

/// Turns the recorder's live 16 kHz audio into a rough transcript while the
/// meeting is still going. Best effort: when the model can't keep up, older
/// pieces are skipped. The final transcript is always made again from the
/// files on disk after the meeting.
actor LiveTranscriptFeed {
    typealias Emit = @Sendable ([TranscriptSegment]) -> Void

    private let transcriber: WhisperTranscriber
    private let emit: Emit
    private var chunkers: [String: LiveChunker] = [:]
    private var inFlight = 0
    private let maxInFlight = 2
    private(set) var skipped = 0

    init(transcriber: WhisperTranscriber, emit: @escaping Emit) {
        self.transcriber = transcriber
        self.emit = emit
    }

    /// Call in order (the coordinator feeds it from one AsyncStream). Cutting
    /// is cheap; transcription runs in the background so audio never waits.
    func append(speaker: String, samples: [Float]) {
        var chunker = chunkers[speaker] ?? LiveChunker()
        let chunks = chunker.append(samples)
        chunkers[speaker] = chunker
        for chunk in chunks { schedule(chunk, speaker: speaker) }
    }

    /// Transcribes what's left at the end of the recording.
    func flush() {
        for speaker in chunkers.keys.sorted() {
            if let chunk = chunkers[speaker]?.flush() { schedule(chunk, speaker: speaker) }
        }
        chunkers.removeAll()
    }

    private func schedule(_ chunk: LiveChunker.Chunk, speaker: String) {
        // Silence costs model time and only produces hallucinations.
        guard LiveChunker.rms(chunk.samples[...]) > 0.003 else { return }
        guard inFlight < maxInFlight else {
            skipped += 1
            return
        }
        inFlight += 1
        Task { await self.transcribe(chunk, speaker: speaker) }
    }

    private func transcribe(_ chunk: LiveChunker.Chunk, speaker: String) async {
        defer { inFlight -= 1 }
        guard let pieces = try? await transcriber.transcribe(samples: chunk.samples) else { return }
        // Segments may arrive out of order; they carry absolute times.
        let segments = HallucinationFilter.clean(pieces.map {
            TranscriptSegment(speaker: speaker, start: chunk.start + $0.start, end: chunk.start + $0.end, text: $0.text)
        })
        if !segments.isEmpty { emit(segments) }
    }
}
