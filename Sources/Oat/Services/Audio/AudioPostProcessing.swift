import Accelerate
import AVFoundation
import Foundation
import OatCore

/// AVFoundation side of the processing pipeline: per-segment loudness (to
/// decide which channel an echo belongs to) and lossless compression once the
/// transcript is safely saved.
struct AVAudioPostProcessor: AudioPostProcessor {
    func relativeEnergies(fileURL: URL, segments: [TranscriptSegment]) -> [Float]? {
        guard !segments.isEmpty, let file = try? AVAudioFile(forReading: fileURL) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        var energies: [Float] = []
        for segment in segments {
            let start = AVAudioFramePosition(max(0, segment.start) * rate)
            let count = AVAudioFrameCount(max(0, segment.end - segment.start) * rate)
            guard count > 0, start < file.length,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
                energies.append(0)
                continue
            }
            file.framePosition = start
            try? file.read(into: buffer, frameCount: count)
            energies.append(AudioRecorder.level(buffer))
        }
        let sorted = energies.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let median = sorted[sorted.count / 2]
        return energies.map { median > 0 ? $0 / median : 1 }
    }

    /// Re-encodes to Apple Lossless (.m4a), typically about half the size of
    /// the raw float CAF, with no loss for a later re-transcription.
    func compress(fileURL: URL) async throws -> URL? {
        guard fileURL.pathExtension.lowercased() == "caf" else { return nil }
        let output = fileURL.deletingPathExtension().appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: output)
        let source = try AVAudioFile(forReading: fileURL)
        let format = source.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitDepthHintKey: 16
        ]
        do {
            let destination = try AVAudioFile(forWriting: output, settings: settings,
                                              commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            let chunk: AVAudioFrameCount = 65_536
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
            while source.framePosition < source.length {
                try source.read(into: buffer, frameCount: chunk)
                if buffer.frameLength == 0 { break }
                try destination.write(from: buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        // Sanity check before the caller deletes the original.
        let check = try AVAudioFile(forReading: output)
        guard abs(Double(check.length) - Double(source.length)) <= format.sampleRate else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        return output
    }
}
