import Foundation
import OatCore

/// The user's preferences, saved as JSON in UserDefaults. Credentials are
/// not here: they live in the Keychain (`KeychainStore`).
@MainActor
final class SettingsStore: ObservableObject {
    static let defaultsKey = "oatSettings"

    @Published var settings: OatSettings {
        didSet { if settings != oldValue { save() } }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = Self.load(from: defaults)
    }

    static func load(from defaults: UserDefaults) -> OatSettings {
        if let data = defaults.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(OatSettings.self, from: data) {
            return saved
        }
        // First launch of this version: carry over the old individual keys.
        var settings = OatSettings()
        if let provider = defaults.string(forKey: "enhancementProvider") {
            settings.enhancementProvider = provider
        }
        if defaults.bool(forKey: "privacyMode") {
            settings.enhancementProvider = EnhancementProvider.local.rawValue
        }
        if defaults.object(forKey: "keepAudio") != nil {
            settings.keepAudio = defaults.bool(forKey: "keepAudio")
        }
        return settings
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    var provider: EnhancementProvider {
        EnhancementProvider(rawValue: settings.enhancementProvider) ?? .cloud
    }
}
