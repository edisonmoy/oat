import OatCore
import SwiftUI

/// The update switch in General settings, with "Check Now" when this build
/// updates itself.
struct UpdateSettings: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        HStack {
            Toggle("Check for updates", isOn: $store.settings.checkForUpdates)
                .onChange(of: store.settings.checkForUpdates) { _, on in env.updater.setAutomatic(on) }
            if env.updater.isEnabled {
                Spacer()
                Button("Check Now") { env.updater.checkForUpdates() }
            }
        }
        if env.updater.isEnabled {
            Text("New versions install themselves when Oat quits.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
