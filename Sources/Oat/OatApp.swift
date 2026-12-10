import AppKit
import OatCore
import ServiceManagement
import SwiftUI

@main
struct OatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var env: AppEnvironment
    @StateObject private var settings: SettingsStore

    init() {
        let settings = SettingsStore()
        let env = AppEnvironment(settings: settings)
        _settings = StateObject(wrappedValue: settings)
        _env = StateObject(wrappedValue: env)
        AppDelegate.environment = env
    }

    var body: some Scene {
        WindowGroup("Oat", id: "main") {
            ContentView()
                .environmentObject(env)
                .environmentObject(env.recording)
                .environmentObject(settings)
                .frame(minWidth: 860, minHeight: 540)
                .tint(.oat)
        }
        .defaultSize(width: 1200, height: 800)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Meeting") { env.requestNewMeeting() }
                    .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("Recording") {
                RecordingCommands(coordinator: env.recording, env: env)
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(env)
                .environmentObject(env.updates)
                .environmentObject(env.updater)
                .environmentObject(env.recording)
                .environmentObject(settings)
                .tint(.oat)
        } label: {
            MenuBarLabel(coordinator: env.recording, calendar: env.calendarService)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(env)
                .environmentObject(settings)
                .tint(.oat)
        }
    }
}

private struct RecordingCommands: View {
    @ObservedObject var coordinator: RecordingCoordinator
    let env: AppEnvironment

    var body: some View {
        Button(coordinator.isRecording ? "Stop Recording" : "Start Recording") {
            Task { await coordinator.toggle(meetingId: nil) }
        }
        .keyboardShortcut("r", modifiers: [.command, .shift])
    }
}

/// App-level behaviour that SwiftUI scenes don't cover: Dock icon, login
/// item, detection start-up, finishing interrupted meetings, and stopping a
/// recording cleanly on quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var environment: AppEnvironment?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let env = Self.environment else { return }
        AppDelegate.applyDockPolicy(showInDock: env.settings.settings.showInDock || Screenshot.page != nil)
        // Screenshots show the window alone: no permission prompts, detection or updates.
        guard Screenshot.page == nil else {
            if Screenshot.dark { NSApp.appearance = NSAppearance(named: .darkAqua) }
            return
        }
        env.recording.startDetection()
        env.recording.resumeInterrupted()
        env.updates.start(every: UpdateChecker.daily) { env.settings.settings.checkForUpdates }
        env.updater.start(automatic: env.settings.settings.checkForUpdates)
        Task { _ = try? await env.calendarService.requestAccess() }
    }

    /// Keep running in the menu bar when the last window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let env = Self.environment, env.recording.isRecording else { return .terminateNow }
        // Finish writing the audio files; processing resumes at next launch.
        Task {
            await env.recording.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @MainActor
    static func applyDockPolicy(showInDock: Bool) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    /// Registers or removes Oat as a login item. Returns an error message.
    @MainActor
    static func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// `Oat -OatScreenshot <page>` opens one page for a screenshot (home, meeting,
/// transcript, chat or connect). CI uses it to show how the app looks:
/// scripts/ui-screenshots.sh.
enum Screenshot {
    static var page: String? { UserDefaults.standard.string(forKey: "OatScreenshot") }
    /// `-OatScreenshotDark YES` takes it in dark mode.
    static var dark: Bool { UserDefaults.standard.bool(forKey: "OatScreenshotDark") }
}
