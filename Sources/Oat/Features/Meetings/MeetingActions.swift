import AppKit
import OatCore

/// Share-menu actions. Each returns what to tell the user, shown in a toast.
@MainActor
struct MeetingActions {
    let env: AppEnvironment
    let meetingId: Int64

    func pushOutputs() async -> String {
        let targets = env.settings.settings.outputTargets(secrets: KeychainStore.secrets())
        guard !targets.isEmpty else {
            return "No integrations are set up. Add Slack, Notion, a webhook or a Markdown folder in Settings › Integrations."
        }
        guard let snapshot = try? MeetingSnapshot.load(meetingId: meetingId, from: env.database) else {
            return "Couldn't read this meeting."
        }
        let logs = await OutputDispatcher(targets: targets, log: env.outputLogRepository)
            .push(meetingId: meetingId, snapshot: snapshot)
        return logs.map { "\($0.target): \($0.status == "ok" ? "sent" : ($0.detail ?? "failed"))" }
            .joined(separator: "\n")
    }

    func createShareLink() async -> String {
        guard let sync = env.settings.settings.syncClient(secrets: KeychainStore.secrets(), database: env.database) else {
            return "Share links need an Oat Cloud server. Set one up in Settings › Cloud."
        }
        do {
            let url = try await sync.share(meetingId: meetingId)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            return "Link copied: \(url.absoluteString)"
        } catch {
            return "Couldn't create a link: \(MeetingProcessor.describe(error))"
        }
    }
}
