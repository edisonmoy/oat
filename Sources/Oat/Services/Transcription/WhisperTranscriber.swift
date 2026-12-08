import Foundation
import OatCore
import WhisperKit

enum TranscriptionError: Error, LocalizedError {
    case modelNotLoaded
    case noResults

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded:
            return "Transcription model not loaded. Open Settings to download a model."
        case .noResults:
            return "No transcription results returned."
        }
    }
}

/// On-device speech-to-text via WhisperKit (CoreML, Apple Neural Engine).
/// Audio never leaves the Mac. An actor, so the live pass and the final pass
/// never run on the model at the same time.
///
/// Decoding uses voice-activity chunking: each speech region is decoded on
/// its own, so a hallucination in one window can't be carried into the next
/// (a lesson from coreyloftus/meeting-scribe). The pipeline also drops
/// non-speech tags and repeated lines afterwards.
actor WhisperTranscriber: SpeechTranscriber {
    /// Fast, ~150 MB, accurate enough for meeting notes.
    static let defaultModel = "openai_whisper-base"

    /// Models offered in Settings: name, and what to expect.
    static let models: [(name: String, label: String)] = [
        ("openai_whisper-base", "Base — fast, ~150 MB"),
        ("openai_whisper-small", "Small — better accuracy, ~500 MB"),
        ("openai_whisper-large-v3-v20240930_turbo", "Large v3 Turbo — best accuracy, ~1.6 GB")
    ]

    private var pipe: WhisperKit?
    private(set) var loadedModel: String?
    private(set) var preferredModel = WhisperTranscriber.defaultModel
    private var loading: Task<WhisperKit, Error>?
    private var loadingName: String?
    private let modelsDirectory: URL?

    init(modelsDirectory: URL? = nil, preferredModel: String = WhisperTranscriber.defaultModel) {
        self.modelsDirectory = modelsDirectory
        self.preferredModel = preferredModel
    }

    var isLoaded: Bool { pipe != nil }

    /// The model to use from now on; it's downloaded and loaded on first use.
    func setPreferredModel(_ name: String) {
        preferredModel = name
    }

    /// Downloads (first time only) and loads `name`, or the preferred model.
    /// Concurrent callers share one load.
    func loadModel(_ name: String? = nil) async throws {
        let name = name ?? preferredModel
        if loadedModel == name, pipe != nil { return }
        if let loading, loadingName == name {
            _ = try await loading.value
            return
        }
        if let modelsDirectory {
            try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        }
        let base = modelsDirectory
        let task = Task { try await WhisperKit(WhisperKitConfig(model: name, downloadBase: base)) }
        loading = task
        loadingName = name
        defer {
            if loadingName == name {
                loading = nil
                loadingName = nil
            }
        }
        let loaded = try await task.value
        pipe = loaded
        loadedModel = name
    }

    private var options: DecodingOptions {
        DecodingOptions(skipSpecialTokens: true, chunkingStrategy: .vad)
    }

    func transcribe(fileURL: URL) async throws -> [TranscriptSegment] {
        try await loadModel()
        guard let pipe else { throw TranscriptionError.modelNotLoaded }
        let results = try await pipe.transcribe(audioPath: fileURL.path, decodeOptions: options)
        return Self.segments(from: results)
    }

    /// Live pass on a short 16 kHz chunk; times are relative to the chunk.
    func transcribe(samples: [Float]) async throws -> [TranscriptSegment] {
        guard let pipe else { throw TranscriptionError.modelNotLoaded }
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return Self.segments(from: results)
    }

    static func segments(from results: [TranscriptionResult]) -> [TranscriptSegment] {
        results.flatMap { result in
            result.segments.compactMap { segment in
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return TranscriptSegment(speaker: "", start: TimeInterval(segment.start),
                                         end: TimeInterval(segment.end), text: text)
            }
        }
    }
}
