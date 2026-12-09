import AppKit
import OatCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            NotesSettings().tabItem { Label("Notes & AI", systemImage: "wand.and.stars") }
            TemplatesSettings().tabItem { Label("Templates", systemImage: "doc.text") }
            RecordingSettings().tabItem { Label("Recording", systemImage: "waveform") }
            IntegrationsSettings().tabItem { Label("Integrations", systemImage: "arrow.up.forward.app") }
            AgentsSettings().tabItem { Label("Agents", systemImage: "point.3.connected.trianglepath.dotted") }
        }
        .frame(width: 560, height: 500)
    }
}

/// A text field bound to a Keychain item.
private struct SecretField: View {
    let title: String
    let key: OatSecrets.Key
    var prompt = ""
    @State private var value = ""

    var body: some View {
        SecureField(title, text: $value, prompt: Text(prompt))
            .onAppear { value = KeychainStore.get(key.rawValue) ?? "" }
            .onChange(of: value) { _, newValue in
                KeychainStore.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: key)
            }
    }
}

private func optionalText(_ binding: Binding<String?>) -> Binding<String> {
    Binding(get: { binding.wrappedValue ?? "" },
            set: { binding.wrappedValue = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 })
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var env: AppEnvironment
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("When a call starts") {
                Picker("Oat should", selection: $store.settings.detectionMode) {
                    Text("Do nothing").tag(DetectionMode.off)
                    Text("Ask to take notes").tag(DetectionMode.prompt)
                    Text("Record automatically").tag(DetectionMode.automatic)
                }
                Toggle("Count browser calls without a calendar event", isOn: $store.settings.browsersAsCalls)
                Text("""
                Oat watches which apps use the microphone (Zoom, Teams, Meet in a browser, …). \
                Browsers only count during a calendar event with a video link unless this is on. \
                Recordings Oat starts stop a minute after the call ends.
                """)
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("App") {
                Toggle("Open at login", isOn: $store.settings.launchAtLogin)
                    .onChange(of: store.settings.launchAtLogin) { _, enabled in
                        loginError = AppDelegate.setLaunchAtLogin(enabled)
                    }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Check for updates", isOn: $store.settings.checkForUpdates)
                Toggle("Show in Dock", isOn: $store.settings.showInDock)
                    .onChange(of: store.settings.showInDock) { _, show in AppDelegate.applyDockPolicy(showInDock: show) }
                Text("Oat always stays in the menu bar.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Data") {
                LabeledContent("Stored in", value: env.root.path)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([env.root]) }
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.settings.detectionMode) { _, _ in env.recording.settingsChanged() }
        .onChange(of: store.settings.browsersAsCalls) { _, _ in env.recording.settingsChanged() }
    }
}

// MARK: - Notes & AI

private struct NotesSettings: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var env: AppEnvironment
    @State private var templates: [Template] = []

    var body: some View {
        Form {
            Section("Writing notes") {
                Picker("Engine", selection: $store.settings.enhancementProvider) {
                    ForEach(EnhancementProvider.allCases) { provider in
                        Text(provider.label).tag(provider.rawValue)
                    }
                }
                Toggle("Write notes automatically after each meeting", isOn: $store.settings.autoEnhance)
                Picker("Default template", selection: $store.settings.defaultTemplateId) {
                    Text("General").tag(Int64?.none)
                    ForEach(templates) { Text($0.name).tag($0.id) }
                }
            }
            Section("Claude") {
                SecretField(title: "API key", key: .anthropicKey, prompt: "sk-ant-…")
                TextField("Model", text: $store.settings.claudeModel)
                Text("""
                Only text (your notes, the transcript and questions) is sent to Claude, never audio. \
                If the model is busy, Anthropic may answer with a fallback model.
                """)
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { templates = (try? env.templateRepository.all(kind: .template)) ?? [] }
    }
}

// MARK: - Templates & recipes

private struct TemplatesSettings: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var kind = TemplateKind.template
    @State private var items: [Template] = []
    @State private var selection: Int64?
    @State private var draft = Template(name: "", systemPrompt: "")

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Picker("", selection: $kind) {
                    Text("Templates").tag(TemplateKind.template)
                    Text("Recipes").tag(TemplateKind.recipe)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)
                List(items, selection: $selection) { item in
                    Text(item.name).tag(item.id)
                }
                HStack {
                    Button { add() } label: { Image(systemName: "plus") }
                    Button { delete() } label: { Image(systemName: "minus") }
                        .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 180)

            Form {
                TextField("Name", text: $draft.name)
                TextEditor(text: $draft.systemPrompt)
                    .font(.callout)
                    .frame(minHeight: 260)
                Text(kind == .template
                     ? "Instructions Claude follows when writing notes with this template."
                     : "A prompt you can run from Ask AI with one click.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Save") { save() }
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .formStyle(.grouped)
            .disabled(selection == nil && draft.id == nil && draft.name.isEmpty && draft.systemPrompt.isEmpty)
        }
        .onAppear(perform: reload)
        .onChange(of: kind) { _, _ in
            selection = nil
            reload()
        }
        .onChange(of: selection) { _, id in
            draft = items.first { $0.id == id } ?? Template(name: "", systemPrompt: "", kind: kind)
        }
    }

    private func reload() {
        items = (try? env.templateRepository.all(kind: kind)) ?? []
    }

    private func add() {
        selection = nil
        draft = Template(name: "New \(kind == .template ? "template" : "recipe")", systemPrompt: "", kind: kind)
    }

    private func save() {
        var template = draft
        template.kind = kind.rawValue
        if let saved = try? env.templateRepository.save(template) {
            reload()
            selection = saved.id
        }
    }

    private func delete() {
        guard let id = selection else { return }
        try? env.templateRepository.delete(id)
        selection = nil
        reload()
    }
}

// MARK: - Recording

private struct RecordingSettings: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var env: AppEnvironment
    @State private var modelStatus = ""
    @State private var downloading = false
    @State private var storageBytes: Int64 = 0

    var body: some View {
        Form {
            Section("Transcription (on this Mac)") {
                Picker("Model", selection: $store.settings.transcriptionModel) {
                    ForEach(WhisperTranscriber.models, id: \.name) { Text($0.label).tag($0.name) }
                }
                .onChange(of: store.settings.transcriptionModel) { _, name in
                    Task { await env.transcriber.setPreferredModel(name) }
                }
                HStack {
                    Button(downloading ? "Downloading…" : "Download now") { download() }
                        .disabled(downloading)
                    Text(modelStatus).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Show a live transcript while recording", isOn: $store.settings.liveTranscript)
            }
            Section("Audio") {
                Toggle("Use the built-in mic when a Bluetooth headset is connected", isOn: $store.settings.pinBuiltInMic)
                Text("Recording from AirPods switches them to low-quality call audio for everyone.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Keep recordings after transcribing", isOn: $store.settings.keepAudio)
                Toggle("Compress kept recordings (lossless)", isOn: $store.settings.compressAudio)
                    .disabled(!store.settings.keepAudio)
                LabeledContent("Recordings use", value: ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))
                Text("Audio never leaves your Mac. It's kept until its transcript is saved, even if you turn this off.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            storageBytes = (try? env.recordingRepository.totalSize()) ?? 0
            let loaded = await env.transcriber.loadedModel
            modelStatus = loaded.map { "Loaded: \($0)" } ?? "Downloads on first use."
        }
    }

    private func download() {
        downloading = true
        modelStatus = "This can take a few minutes…"
        let name = store.settings.transcriptionModel
        Task {
            do {
                try await env.transcriber.loadModel(name)
                modelStatus = "Ready: \(name)"
            } catch {
                modelStatus = "Failed: \(MeetingProcessor.describe(error))"
            }
            downloading = false
        }
    }
}

// MARK: - Integrations & cloud

private struct IntegrationsSettings: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var env: AppEnvironment
    @State private var syncStatus = ""

    var body: some View {
        Form {
            Section {
                Toggle("Send notes to these when a meeting is ready", isOn: $store.settings.autoPush)
            }
            Section("Markdown folder (Obsidian, Dropbox, …)") {
                HStack {
                    TextField("Folder", text: optionalText($store.settings.markdownFolder), prompt: Text("Not set"))
                    Button("Choose…") { chooseFolder() }
                }
            }
            Section("Slack") {
                Toggle("Post a summary to Slack", isOn: $store.settings.slackEnabled)
                SecretField(title: "Incoming webhook URL", key: .slackWebhook, prompt: "https://hooks.slack.com/services/…")
            }
            Section("Notion") {
                TextField("Parent page or database", text: optionalText($store.settings.notionParent),
                          prompt: Text("Notion URL or ID"))
                SecretField(title: "Integration token", key: .notionToken, prompt: "secret_… or ntn_…")
                Text("Share the page with your integration in Notion first.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Webhook (Zapier, n8n, your own service)") {
                TextField("URL", text: optionalText($store.settings.webhookURL), prompt: Text("https://…"))
                SecretField(title: "Bearer token (optional)", key: .webhookToken)
            }
            Section("Oat Cloud: sync, share links and remote MCP") {
                TextField("Server", text: optionalText($store.settings.cloudServer), prompt: Text("https://oat.example.com"))
                SecretField(title: "Token", key: .cloudToken)
                HStack {
                    Button("Sync now") { syncNow() }
                    Text(syncStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        // Non-blocking: the rest of Settings stays usable while it's open.
        panel.begin { response in
            if response == .OK, let url = panel.url { store.settings.markdownFolder = url.path }
        }
    }

    private func syncNow() {
        guard let client = store.settings.syncClient(secrets: KeychainStore.secrets(), database: env.database) else {
            syncStatus = "Set a server and token first."
            return
        }
        syncStatus = "Syncing…"
        Task {
            do {
                let report = try await client.syncChanged()
                syncStatus = "Uploaded \(report.uploaded) meetings."
            } catch {
                syncStatus = MeetingProcessor.describe(error)
            }
        }
    }
}

// MARK: - Agents (MCP)

private struct AgentsSettings: View {
    private var serverPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/oat-mcp").path
    }

    private var claudeCommand: String { "claude mcp add oat -- \"\(serverPath)\"" }

    private var jsonConfig: String {
        """
        {
          "mcpServers": {
            "oat": { "command": "\(serverPath)" }
          }
        }
        """
    }

    var body: some View {
        Form {
            Section("Give your agents your meetings") {
                Text("""
                Oat includes an MCP server, so Claude Code, Claude Desktop, Cursor and other agents can \
                list, search and read your meetings: notes, transcripts, recordings, people, action items \
                and insights. It only reads; nothing leaves your Mac unless the agent sends it somewhere.
                """)
                .font(.callout)
            }
            Section("Claude Code") {
                CopyRow(text: claudeCommand)
            }
            Section("Claude Desktop, Cursor and others (JSON config)") {
                CopyRow(text: jsonConfig)
            }
            Section("Command line") {
                CopyRow(text: "\"\(Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/oatctl").path)\" list")
            }
        }
        .formStyle(.grouped)
    }
}

private struct CopyRow: View {
    let text: String

    var body: some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}
