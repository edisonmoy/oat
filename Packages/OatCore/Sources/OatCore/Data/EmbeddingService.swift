import Foundation

/// Orchestrates chunking text and writing embeddings to the database.
/// Called after note saves and after transcription completes.
public struct EmbeddingService: Sendable {
    public let embedder: any Embedder
    public let repository: EmbeddingRepository

    public init(embedder: any Embedder, repository: EmbeddingRepository) {
        self.embedder = embedder
        self.repository = repository
    }

    // MARK: - Indexing

    public func indexNote(_ note: Note) throws {
        guard let noteId = note.id else { return }
        let text = note.contentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            try repository.deleteForSource(kind: "note", sourceId: noteId)
            return
        }
        let records = chunk(text, maxChars: 500).enumerated().compactMap { i, chunk -> EmbeddingRecord? in
            let vec = embedder.embed(chunk)
            guard !vec.isEmpty else { return nil }
            return EmbeddingRecord(
                sourceKind: "note", sourceId: noteId,
                meetingId: note.meetingId, chunkIndex: i,
                chunkText: chunk, vector: vec
            )
        }
        try repository.replaceAll(sourceKind: "note", sourceId: noteId, records: records)
    }

    /// Replaces all transcript embeddings for a meeting. Each chunk's
    /// `sourceId` is the id of its first segment, so a hit can jump to it.
    public func indexTranscriptSegments(_ segments: [TranscriptSegmentRecord], meetingId: Int64) throws {
        let grouped = groupSegments(segments, maxChars: 300)
        let records = grouped.enumerated().compactMap { i, pair -> EmbeddingRecord? in
            let vec = embedder.embed(pair.text)
            guard !vec.isEmpty else { return nil }
            return EmbeddingRecord(
                sourceKind: "transcript", sourceId: pair.anchorId,
                meetingId: meetingId, chunkIndex: i,
                chunkText: pair.text, vector: vec
            )
        }
        try repository.replaceAll(sourceKind: "transcript", meetingId: meetingId, records: records)
    }

    // MARK: - Chunking

    /// Splits text into chunks of at most `maxChars` characters, breaking at
    /// paragraph boundaries first, then sentence boundaries. A single sentence
    /// longer than `maxChars` becomes its own chunk.
    public func chunk(_ text: String, maxChars: Int) -> [String] {
        guard !text.isEmpty, maxChars > 0 else { return [] }
        var chunks: [String] = []
        var current = ""
        for para in text.components(separatedBy: "\n\n") {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !current.isEmpty, current.count + 2 + trimmed.count <= maxChars {
                current += "\n\n" + trimmed
                continue
            }
            if !current.isEmpty { chunks.append(current) }
            current = trimmed.count <= maxChars ? trimmed : splitBySentences(trimmed, maxChars: maxChars, into: &chunks)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Splits a long paragraph at ". " boundaries, appending complete chunks to
    /// `chunks` and returning whatever is left as the new `current` accumulator.
    private func splitBySentences(_ text: String, maxChars: Int, into chunks: inout [String]) -> String {
        var current = ""
        for sentence in text.components(separatedBy: ". ") {
            let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { continue }
            if current.isEmpty {
                current = s
            } else if current.count + 2 + s.count <= maxChars {
                current += ". " + s
            } else {
                chunks.append(current)
                current = s
            }
        }
        return current
    }

    // MARK: - Helpers

    private func groupSegments(
        _ segments: [TranscriptSegmentRecord],
        maxChars: Int
    ) -> [(anchorId: Int64, text: String)] {
        var result: [(anchorId: Int64, text: String)] = []
        var current = ""
        var anchorId: Int64 = 0
        for seg in segments {
            guard let segId = seg.id else { continue }
            if current.isEmpty {
                current = seg.text
                anchorId = segId
            } else if current.count + 1 + seg.text.count <= maxChars {
                current += " " + seg.text
            } else {
                result.append((anchorId: anchorId, text: current))
                current = seg.text
                anchorId = segId
            }
        }
        if !current.isEmpty { result.append((anchorId: anchorId, text: current)) }
        return result
    }
}
