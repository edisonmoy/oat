import Foundation

/// The user's preferences. Stored as JSON by the app; secrets live in the
/// Keychain (`OatSecrets`), never here.
public struct OatSettings: Codable, Equatable, Sendable {
    // Detection
    public var detectionMode: DetectionMode = .prompt
    public var browsersAsCalls = false

    // App
    public var showInDock = true
    public var launchAtLogin = false
    public var checkForUpdates = true

    // Notes
    public var enhancementProvider = "cloud"
    public var claudeModel = ClaudeClient.defaultModel
    public var autoEnhance = true
    public var defaultTemplateId: Int64?

    // Audio
    /// WhisperKit model name, e.g. "openai_whisper-base".
    public var transcriptionModel = "openai_whisper-base"
    public var keepAudio = true
    public var compressAudio = true
    public var pinBuiltInMic = true
    public var liveTranscript = true

    // Outputs: pushed automatically when a meeting is ready
    public var autoPush = true
    public var markdownFolder: String?
    public var slackEnabled = false
    public var notionParent: String?
    public var webhookURL: String?

    // Cloud
    public var cloudServer: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        // Every key is optional so new settings never break old saved ones.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OatSettings()
        detectionMode = (try? c.decodeIfPresent(DetectionMode.self, forKey: .detectionMode)) ?? d.detectionMode
        browsersAsCalls = try c.decodeIfPresent(Bool.self, forKey: .browsersAsCalls) ?? d.browsersAsCalls
        showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? d.showInDock
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? d.checkForUpdates
        enhancementProvider = try c.decodeIfPresent(String.self, forKey: .enhancementProvider) ?? d.enhancementProvider
        claudeModel = try c.decodeIfPresent(String.self, forKey: .claudeModel) ?? d.claudeModel
        autoEnhance = try c.decodeIfPresent(Bool.self, forKey: .autoEnhance) ?? d.autoEnhance
        defaultTemplateId = try c.decodeIfPresent(Int64.self, forKey: .defaultTemplateId)
        transcriptionModel = try c.decodeIfPresent(String.self, forKey: .transcriptionModel) ?? d.transcriptionModel
        keepAudio = try c.decodeIfPresent(Bool.self, forKey: .keepAudio) ?? d.keepAudio
        compressAudio = try c.decodeIfPresent(Bool.self, forKey: .compressAudio) ?? d.compressAudio
        pinBuiltInMic = try c.decodeIfPresent(Bool.self, forKey: .pinBuiltInMic) ?? d.pinBuiltInMic
        liveTranscript = try c.decodeIfPresent(Bool.self, forKey: .liveTranscript) ?? d.liveTranscript
        autoPush = try c.decodeIfPresent(Bool.self, forKey: .autoPush) ?? d.autoPush
        markdownFolder = try c.decodeIfPresent(String.self, forKey: .markdownFolder)
        slackEnabled = try c.decodeIfPresent(Bool.self, forKey: .slackEnabled) ?? d.slackEnabled
        notionParent = try c.decodeIfPresent(String.self, forKey: .notionParent)
        webhookURL = try c.decodeIfPresent(String.self, forKey: .webhookURL)
        cloudServer = try c.decodeIfPresent(String.self, forKey: .cloudServer)
    }

    /// Output targets the user has configured, given their secrets.
    public func outputTargets(secrets: OatSecrets) -> [any OutputTarget] {
        var targets: [any OutputTarget] = []
        if let folder = Self.nonEmpty(markdownFolder) {
            targets.append(MarkdownFolderOutput(directory: URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)))
        }
        if slackEnabled, let hook = Self.nonEmpty(secrets.slackWebhook).flatMap(URL.init(string:)) {
            targets.append(SlackWebhookOutput(webhookURL: hook))
        }
        if let parent = Self.nonEmpty(notionParent), let token = Self.nonEmpty(secrets.notionToken) {
            targets.append(NotionOutput(token: token, parent: parent))
        }
        if let url = Self.nonEmpty(webhookURL).flatMap(URL.init(string:)) {
            targets.append(WebhookOutput(url: url, bearerToken: Self.nonEmpty(secrets.webhookToken)))
        }
        return targets
    }

    /// Cloud sync client, when a server and token are set.
    public func syncClient(secrets: OatSecrets, database: AppDatabase) -> SyncClient? {
        guard let server = Self.nonEmpty(cloudServer).flatMap(URL.init(string:)),
              let token = Self.nonEmpty(secrets.cloudToken) else { return nil }
        return SyncClient(server: server, token: token, database: database)
    }

    static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

/// Credentials, kept in the Keychain by the app.
public struct OatSecrets: Equatable, Sendable {
    public var anthropicKey: String?
    public var slackWebhook: String?
    public var notionToken: String?
    public var webhookToken: String?
    public var cloudToken: String?

    public init(anthropicKey: String? = nil, slackWebhook: String? = nil, notionToken: String? = nil,
                webhookToken: String? = nil, cloudToken: String? = nil) {
        self.anthropicKey = anthropicKey
        self.slackWebhook = slackWebhook
        self.notionToken = notionToken
        self.webhookToken = webhookToken
        self.cloudToken = cloudToken
    }

    /// Keychain account names.
    public enum Key: String, CaseIterable, Sendable {
        case anthropicKey = "anthropicAPIKey"
        case slackWebhook = "slackWebhookURL"
        case notionToken = "notionToken"
        case webhookToken = "webhookToken"
        case cloudToken = "oatCloudToken"
    }

    public init(lookup: (Key) -> String?) {
        self.init(anthropicKey: lookup(.anthropicKey), slackWebhook: lookup(.slackWebhook),
                  notionToken: lookup(.notionToken), webhookToken: lookup(.webhookToken), cloudToken: lookup(.cloudToken))
    }
}

extension MeetingProcessor.Options {
    public init(settings: OatSettings) {
        self.init()
        enhance = settings.autoEnhance
        keepAudio = settings.keepAudio
        compressAudio = settings.compressAudio
        pushOutputs = settings.autoPush
    }
}
