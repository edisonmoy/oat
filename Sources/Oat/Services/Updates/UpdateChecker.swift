import Foundation
import OatCore

/// Looks for a newer release once a day and publishes it for the menu bar.
/// It only reads GitHub's public releases list; installing stays manual
/// (download the DMG, drag to Applications).
@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var available: AppRelease?

    let currentVersion: String
    private let latest: @Sendable (String) async throws -> AppRelease?
    private var loop: Task<Void, Never>?

    init(currentVersion: String = UpdateChecker.bundleVersion,
         latest: @escaping @Sendable (String) async throws -> AppRelease? = { try await UpdateCheck().update(from: $0) }) {
        self.currentVersion = currentVersion
        self.latest = latest
    }

    nonisolated static var bundleVersion: String { version(from: Bundle.main.infoDictionary) }

    /// The marketing version in an Info.plist, or "0" when it has none.
    nonisolated static func version(from info: [String: Any]?) -> String {
        info?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// How often the app looks for a new release.
    static let daily: Duration = .seconds(24 * 60 * 60)

    /// Checks now, then every `interval`, while `enabled()` is true.
    func start(every interval: Duration, enabled: @escaping @MainActor () -> Bool) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                if enabled() { await self?.checkNow() }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// A failed check (offline, rate-limited) keeps what we knew before.
    func checkNow() async {
        guard let result = try? await latest(currentVersion) else { return }
        available = result
    }
}
