import Foundation
import Sparkle

/// Installs updates in place with Sparkle: it checks the release feed once a
/// day, downloads a newer version in the background and swaps it in when Oat
/// quits (or right away from "Install update"). Downloads must be signed
/// with the key whose public half release builds carry (SUPublicEDKey);
/// builds without one, like local builds, leave updating to UpdateChecker's
/// download link.
@MainActor
final class AppUpdater: ObservableObject {
    private let controller: SPUStandardUpdaterController?

    init(publicKey: String? = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) {
        guard let publicKey, !publicKey.isEmpty else {
            controller = nil
            return
        }
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                  userDriverDelegate: nil)
    }

    /// Whether this build updates itself.
    var isEnabled: Bool { controller != nil }

    func start(automatic: Bool) {
        guard let controller else { return }
        controller.startUpdater()
        setAutomatic(automatic)
    }

    /// "Check for updates" in Settings: daily checks and quiet installs.
    func setAutomatic(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
        controller?.updater.automaticallyDownloadsUpdates = on
    }

    /// Looks now and shows Sparkle's window: what's new, Install and Relaunch.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}
