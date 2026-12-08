import AppKit
import CoreAudio
import Foundation
import OatCore

/// Which other apps are using the microphone right now, read from Core
/// Audio's process list (macOS 14.2+). Polled: Core Audio offers no
/// notification for another process starting input.
///
/// Nothing is recorded or listened to here; it only reads which processes
/// have input running, the same thing the orange mic indicator shows.
enum MicActivityMonitor {
    /// Apps other than Oat with mic input running. Empty on macOS < 14.2.
    static func activeInputApps() -> [AudioClientApp] {
        guard #available(macOS 14.2, *) else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        var apps: [AudioClientApp] = []
        for process in processObjects() {
            guard isRunningInput(process),
                  let pid = pid(of: process), pid != ownPID,
                  let rawId = bundleId(of: process) else { continue }
            let bundleId = MeetingDetector.normalizeBundleId(rawId)
            guard seen.insert(bundleId).inserted else { continue }
            apps.append(AudioClientApp(bundleId: bundleId, name: displayName(bundleId: bundleId, pid: pid)))
        }
        return apps.sorted { $0.bundleId < $1.bundleId }
    }

    private static func displayName(bundleId: String, pid: pid_t) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
           let name = app.localizedName {
            return name
        }
        return NSRunningApplication(processIdentifier: pid)?.localizedName ?? bundleId
    }

    // MARK: - Core Audio

    @available(macOS 14.2, *)
    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    @available(macOS 14.2, *)
    private static func isRunningInput(_ process: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    @available(macOS 14.2, *)
    private static func pid(of process: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @available(macOS 14.2, *)
    private static func bundleId(of process: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() as String?, !string.isEmpty else { return nil }
        return string
    }
}
