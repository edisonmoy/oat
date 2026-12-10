import AppKit
import OatCore
import SwiftUI

/// How an agent reaches Oat's MCP server and CLI inside this app bundle.
enum AgentSetup {
    static var serverPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/oat-mcp").path
    }

    static var cliPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/oatctl").path
    }

    static var claudeCommand: String { "claude mcp add oat -- \"\(serverPath)\"" }

    static var jsonConfig: String {
        """
        {
          "mcpServers": {
            "oat": { "command": "\(serverPath)" }
          }
        }
        """
    }

    static var cliExample: String { "\"\(cliPath)\" list" }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Connect: give agents your meetings over MCP, and send notes to other apps.
struct ConnectView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var copied: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text("Connect").font(.oatDisplay(34))
                hero
                agents
                outputs
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Color.oatPaper)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = nil
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CONNECT AGENTS")
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(Color.oat)
            Text("Bring your meeting notes to your AI tools")
                .font(.title2.weight(.medium))
            Text("""
            Claude, Cursor and other agents can list, search and read your meetings over MCP: \
            notes, transcripts, people and action items. It runs on your Mac and only reads.
            """)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 520, alignment: .leading)
            Button {
                copy(AgentSetup.claudeCommand, as: "hero")
            } label: {
                Label(copied == "hero" ? "Copied — paste it in a terminal" : "Copy the Claude Code command",
                      systemImage: copied == "hero" ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.pillProminent)
            .padding(.top, 6)
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color.oat.opacity(0.16), Color.oat.opacity(0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    private var agents: some View {
        section("Agents", subtitle: "Put your Oat meetings to work in other apps") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                ConnectorCard(symbol: "terminal", name: "Claude Code", detail: "Add Oat with one command",
                              action: copied == "code" ? "Copied" : "Copy command") {
                    copy(AgentSetup.claudeCommand, as: "code")
                }
                ConnectorCard(symbol: "bubble.left.and.text.bubble.right", name: "Claude Desktop",
                              detail: "Paste into claude_desktop_config.json",
                              action: copied == "desktop" ? "Copied" : "Copy config") {
                    copy(AgentSetup.jsonConfig, as: "desktop")
                }
                ConnectorCard(symbol: "cube", name: "Cursor and others", detail: "Any MCP client, same JSON config",
                              action: copied == "cursor" ? "Copied" : "Copy config") {
                    copy(AgentSetup.jsonConfig, as: "cursor")
                }
                ConnectorCard(symbol: "chevron.left.forwardslash.chevron.right", name: "Command line",
                              detail: "oatctl lists, exports and searches", action: copied == "cli" ? "Copied" : "Copy") {
                    copy(AgentSetup.cliExample, as: "cli")
                }
            }
        }
    }

    private var outputs: some View {
        let s = settings.settings
        return section("Send notes", subtitle: s.autoPush ? "After each meeting, notes go to these automatically"
                                                           : "Send a meeting from its Share menu") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                OutputCard(symbol: "folder", name: "Markdown folder", detail: "Obsidian, Dropbox, iCloud",
                           on: OatSettings.nonEmptyValue(s.markdownFolder))
                OutputCard(symbol: "number", name: "Slack", detail: "Post a summary to a channel", on: s.slackEnabled)
                OutputCard(symbol: "doc.richtext", name: "Notion", detail: "A page per meeting",
                           on: OatSettings.nonEmptyValue(s.notionParent))
                OutputCard(symbol: "arrow.up.forward.app", name: "Webhook", detail: "Zapier, n8n or your own service",
                           on: OatSettings.nonEmptyValue(s.webhookURL))
            }
        }
    }

    private func section<Content: View>(_ title: String, subtitle: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).foregroundStyle(.secondary)
            }
            content()
        }
    }

    private func copy(_ text: String, as key: String) {
        AgentSetup.copy(text)
        copied = key
    }
}

private struct ConnectorCard: View {
    let symbol: String
    let name: String
    let detail: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ConnectorIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 15, weight: .medium))
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(action, action: perform).buttonStyle(.pill)
        }
        .padding(16)
        .oatCard()
    }
}

private struct OutputCard: View {
    let symbol: String
    let name: String
    let detail: String
    let on: Bool

    var body: some View {
        HStack(spacing: 14) {
            ConnectorIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 15, weight: .medium))
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if on {
                Label("On", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(Color.oatMeText)
            } else {
                SettingsLink { Text("Set up") }.buttonStyle(.pill)
            }
        }
        .padding(16)
        .oatCard()
    }
}

private struct ConnectorIcon: View {
    let symbol: String

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.oatPaper)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.oatHairline))
            .overlay(Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(.primary))
            .frame(width: 46, height: 46)
    }
}

private extension OatSettings {
    static func nonEmptyValue(_ value: String?) -> Bool {
        !(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}
