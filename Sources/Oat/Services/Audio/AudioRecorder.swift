import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import OatCore
import ScreenCaptureKit

/// Receives live audio for the trailing transcript: 16 kHz mono samples,
/// tagged "me" (mic) or "them" (system audio).
typealias LiveSamplesHandler = @Sendable (_ speaker: String, _ samples: [Float]) -> Void

/// Files written for one recording, relative to its directory.
struct CaptureFiles: Equatable {
    var mic: String?
    var system: String?
}

enum AudioCaptureError: Error, LocalizedError {
    case microphoneUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .microphoneUnavailable(let reason):
            return "Couldn't start the microphone: \(reason). Check System Settings › Privacy & Security › Microphone."
        }
    }
}

/// Records the microphone and system audio as two separate files, which is
/// what gives near-free "Me" vs "Them" labels.
///
/// Lessons applied (from coreyloftus/meeting-scribe):
/// * System audio is captured with `excludesCurrentProcessAudio = false`;
///   excluding the current process silences the whole stream on macOS 15+.
/// * When the default input is a Bluetooth headset, the mic is pinned to the
///   built-in one. Opening a Bluetooth mic switches the headset to its
///   low-quality call profile, which ruins both channels.
/// * Both channels are also resampled to 16 kHz for the live transcript; the
///   files on disk keep the native format for the final, careful pass.
final class AudioRecorder: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var _micLevel: Float = 0
    private var _systemLevel: Float = 0
    var micLevel: Float { lock.withLock { _micLevel } }
    var systemLevel: Float { lock.withLock { _systemLevel } }
    /// Set when system audio couldn't start (e.g. no Screen Recording permission).
    private(set) var systemAudioError: String?

    private var engine: AVAudioEngine?
    private var micFile: AVAudioFile?
    private var micResampler: Resampler?

    private var stream: SCStream?
    private let systemQueue = DispatchQueue(label: "oat.system-audio", qos: .userInitiated)
    private var systemFile: AVAudioFile?
    private var systemResampler: Resampler?
    private var systemURL: URL?

    private var onSamples: LiveSamplesHandler?

    // MARK: - Start / stop

    func start(directory: URL, pinBuiltInMic: Bool, onSamples: LiveSamplesHandler?) async throws -> CaptureFiles {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.onSamples = onSamples
        var files = CaptureFiles()
        try startMic(url: directory.appendingPathComponent("mic.caf"), pinBuiltIn: pinBuiltInMic)
        files.mic = "mic.caf"
        do {
            try await startSystem(url: directory.appendingPathComponent("system.caf"))
            files.system = "system.caf"
            systemAudioError = nil
        } catch {
            // Mic-only is still useful; the UI explains what's missing.
            systemAudioError = error.localizedDescription
        }
        return files
    }

    func stop() async {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        // Let any in-flight system buffers land before closing the file.
        systemQueue.sync {
            systemFile = nil
            systemResampler = nil
        }
        lock.withLock {
            micFile = nil
            micResampler = nil
            _micLevel = 0
            _systemLevel = 0
        }
        onSamples = nil
    }

    // MARK: - Microphone

    private func startMic(url: URL, pinBuiltIn: Bool) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if pinBuiltIn, AudioDevices.defaultInputIsBluetooth(), let builtIn = AudioDevices.builtInInput(),
           let unit = input.audioUnit {
            var device = builtIn
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioCaptureError.microphoneUnavailable("no input device")
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        lock.withLock {
            micFile = file
            micResampler = Resampler(from: format)
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.handleMic(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw AudioCaptureError.microphoneUnavailable(error.localizedDescription)
        }
        self.engine = engine
    }

    private func handleMic(_ buffer: AVAudioPCMBuffer) {
        let (file, resampler) = lock.withLock { (micFile, micResampler) }
        try? file?.write(from: buffer)
        let level = Self.level(buffer)
        lock.withLock { _micLevel = level }
        if let onSamples, let samples = resampler?.convert(buffer), !samples.isEmpty {
            onSamples(Speaker.me, samples)
        }
    }

    // MARK: - System audio (ScreenCaptureKit)

    private func startSystem(url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw AudioCaptureError.microphoneUnavailable("no display") }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = false
        config.sampleRate = 48_000
        config.channelCount = 2
        // Audio only in practice: a tiny, slow video stream keeps ScreenCaptureKit happy.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        systemURL = url
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: systemQueue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: systemQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    /// Runs on `systemQueue`.
    fileprivate func handleSystem(_ sample: CMSampleBuffer) {
        guard let buffer = Self.pcmBuffer(from: sample) else { return }
        if systemFile == nil, let url = systemURL {
            systemFile = try? AVAudioFile(forWriting: url, settings: buffer.format.settings,
                                          commonFormat: buffer.format.commonFormat, interleaved: buffer.format.isInterleaved)
            systemResampler = Resampler(from: buffer.format)
        }
        try? systemFile?.write(from: buffer)
        let level = Self.level(buffer)
        lock.withLock { _systemLevel = level }
        if let onSamples, let samples = systemResampler?.convert(buffer), !samples.isEmpty {
            onSamples(Speaker.them, samples)
        }
    }

    // MARK: - Helpers

    static func pcmBuffer(from sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
        var asbd = asbdPointer.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }

    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(data[0], 1, &rms, vDSP_Length(buffer.frameLength))
        return min(1, rms * 10)
    }
}

extension AudioRecorder: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        handleSystem(sampleBuffer)
    }
}

/// Streaming conversion to 16 kHz mono Float32 for Whisper.
final class Resampler {
    static let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let converter: AVAudioConverter

    init?(from format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: format, to: Self.outputFormat) else { return nil }
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let ratio = Self.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}

/// Core Audio device lookups.
enum AudioDevices {
    static func defaultInputIsBluetooth() -> Bool {
        guard let device = defaultInput() else { return false }
        let transport = transportType(of: device)
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    static func builtInInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            return nil
        }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else {
            return nil
        }
        return devices.first { transportType(of: $0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }
    }

    static func transportType(of device: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        return transport
    }

    static func hasInput(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
}
