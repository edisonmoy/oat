import AppKit
import AVFoundation
import OatCore
import SwiftUI
import XCTest
@testable import Oat

// MARK: - KeychainStore

final class KeychainStoreTests: XCTestCase {
    // A per-run key so tests never touch real credentials.
    private let testKey = "com.oat.test.\(UUID().uuidString)"

    override func tearDown() {
        KeychainStore.set(nil, for: testKey)
    }

    func testSetAndGet() {
        KeychainStore.set("secret-value", for: testKey)
        XCTAssertEqual(KeychainStore.get(testKey), "secret-value")
    }

    func testSetNilClearsExistingValue() {
        KeychainStore.set("secret-value", for: testKey)
        KeychainStore.set(nil, for: testKey)
        XCTAssertNil(KeychainStore.get(testKey))
    }

    func testSetEmptyStringClearsExistingValue() {
        KeychainStore.set("secret-value", for: testKey)
        KeychainStore.set("", for: testKey)
        XCTAssertNil(KeychainStore.get(testKey))
    }

    func testGetMissingKeyReturnsNil() {
        XCTAssertNil(KeychainStore.get("com.oat.test.key.definitely.missing"))
    }

    func testSetByKeyAndRestore() {
        // A real credential slot: keep whatever the user has and put it back.
        let key = OatSecrets.Key.webhookToken
        let saved = KeychainStore.get(key.rawValue)
        defer { KeychainStore.set(saved, for: key) }
        KeychainStore.set("test-token", for: key)
        XCTAssertEqual(KeychainStore.secrets().webhookToken, "test-token")
        KeychainStore.set(nil, for: key)
        XCTAssertNil(KeychainStore.get(key.rawValue))
    }

    func testSecretsReadsEveryKey() {
        // Reads whatever is stored; the call must not crash and must map keys.
        let secrets = KeychainStore.secrets()
        XCTAssertEqual(secrets.anthropicKey, KeychainStore.get(OatSecrets.Key.anthropicKey.rawValue))
        XCTAssertEqual(secrets.cloudToken, KeychainStore.get(OatSecrets.Key.cloudToken.rawValue))
    }
}

// MARK: - SettingsStore

@MainActor
final class SettingsStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "oat.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testDefaultsOnFirstLaunch() {
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.settings, OatSettings())
        XCTAssertEqual(store.provider, .cloud)
    }

    func testChangesPersist() {
        let store = SettingsStore(defaults: defaults)
        store.settings.detectionMode = .automatic
        store.settings.markdownFolder = "~/Notes"
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.settings.detectionMode, .automatic)
        XCTAssertEqual(reloaded.settings.markdownFolder, "~/Notes")
    }

    func testCarriesOverOldKeys() {
        defaults.set("cloud", forKey: "enhancementProvider")
        defaults.set(true, forKey: "privacyMode")
        defaults.set(false, forKey: "keepAudio")
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.provider, .local)
        XCTAssertFalse(store.settings.keepAudio)
    }

    func testOldProviderWithoutPrivacyMode() {
        defaults.set("local", forKey: "enhancementProvider")
        XCTAssertEqual(SettingsStore(defaults: defaults).provider, .local)
    }

    func testUnknownProviderFallsBackToCloud() {
        let store = SettingsStore(defaults: defaults)
        store.settings.enhancementProvider = "something-else"
        XCTAssertEqual(store.provider, .cloud)
    }
}

// MARK: - EnhancementProvider

final class EnhancementProviderTests: XCTestCase {
    func testIdentifiersAndLabels() {
        XCTAssertEqual(EnhancementProvider.allCases.map(\.id), ["cloud", "local"])
        XCTAssertTrue(EnhancementProvider.cloud.label.contains("Claude"))
        XCTAssertTrue(EnhancementProvider.local.label.contains("this Mac"))
    }
}

// MARK: - Recording helpers

@MainActor
final class RecordingHelperTests: XCTestCase {
    func testEachRecordingGetsItsOwnFolder() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let folder = RecordingCoordinator.partFolder(meetingId: 42, at: date)
        XCTAssertTrue(folder.hasPrefix("42/"))
        XCTAssertNotEqual(folder, RecordingCoordinator.partFolder(meetingId: 42, at: date.addingTimeInterval(1)))
    }
}

// MARK: - AVAudioPostProcessor

final class AudioPostProcessorTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("oat-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 4 s of 48 kHz mono float audio: quiet for 2 s, then loud.
    private func makeCAF() throws -> URL {
        let url = dir.appendingPathComponent("mic.caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames: AVAudioFrameCount = 48_000 * 4
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(frames) {
            let amplitude: Float = i < 96_000 ? 0.01 : 0.5
            data[i] = amplitude * sinf(Float(i) * 2 * .pi * 440 / 48_000)
        }
        try file.write(from: buffer)
        return url
    }

    func testRelativeEnergiesFollowLoudness() throws {
        let url = try makeCAF()
        let segments = [
            TranscriptSegment(speaker: "me", start: 0, end: 2, text: "quiet"),
            TranscriptSegment(speaker: "me", start: 2, end: 4, text: "loud"),
            TranscriptSegment(speaker: "me", start: 10, end: 12, text: "past the end")
        ]
        let energies = try XCTUnwrap(AVAudioPostProcessor().relativeEnergies(fileURL: url, segments: segments))
        XCTAssertEqual(energies.count, 3)
        XCTAssertLessThan(energies[0], energies[1])
        XCTAssertEqual(energies[2], 0)
    }

    func testRelativeEnergiesNilWithoutSegmentsOrFile() {
        let processor = AVAudioPostProcessor()
        XCTAssertNil(processor.relativeEnergies(fileURL: dir.appendingPathComponent("missing.caf"),
                                                segments: [TranscriptSegment(speaker: "me", start: 0, end: 1, text: "x")]))
        XCTAssertNil(processor.relativeEnergies(fileURL: dir, segments: []))
    }

    func testCompressIsLosslessAndSmaller() async throws {
        let url = try makeCAF()
        let result = try await AVAudioPostProcessor().compress(fileURL: url)
        let compressed = try XCTUnwrap(result)
        XCTAssertEqual(compressed.pathExtension, "m4a")
        let original = try AVAudioFile(forReading: url)
        let encoded = try AVAudioFile(forReading: compressed)
        XCTAssertEqual(Double(encoded.length), Double(original.length), accuracy: 48_000)
        let originalSize = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let encodedSize = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: compressed.path)[.size] as? Int)
        XCTAssertLessThan(encodedSize, originalSize)
    }

    func testCompressSkipsNonCAF() async throws {
        let url = dir.appendingPathComponent("already.m4a")
        try Data().write(to: url)
        let result = try await AVAudioPostProcessor().compress(fileURL: url)
        XCTAssertNil(result)
    }
}

final class ThemeTests: XCTestCase {
    func testAccentColorIsInTheAppBundle() throws {
        let color = try XCTUnwrap(NSColor(named: "AccentColor"), "AccentColor missing from Assets.xcassets")
        var resolved: NSColor?
        try XCTUnwrap(NSAppearance(named: .aqua)).performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        let light = try XCTUnwrap(resolved)
        XCTAssertEqual(light.redComponent * 255, 0x9C, accuracy: 1.5)
        XCTAssertEqual(light.greenComponent * 255, 0x5B, accuracy: 1.5)
        XCTAssertEqual(light.blueComponent * 255, 0x22, accuracy: 1.5)
        _ = Color.oat
    }
}
