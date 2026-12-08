import AppKit
import OatCore
import SwiftUI

/// A small floating "Record this meeting?" card in the top-right corner, like
/// a notification. It never takes focus from the call.
@MainActor
final class MeetingPromptPanel {
    private weak var coordinator: RecordingCoordinator?
    private var panel: NSPanel?

    init(coordinator: RecordingCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        guard let coordinator else { return }
        let panel = self.panel ?? makePanel(coordinator: coordinator)
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel(coordinator: RecordingCoordinator) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 96),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: MeetingPromptView(coordinator: coordinator))
        return panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16))
    }
}

private struct MeetingPromptView: View {
    @ObservedObject var coordinator: RecordingCoordinator

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.prompt?.suggestedTitle ?? "Meeting")
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack {
                    Button("Take notes") { coordinator.acceptPrompt() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Not now") { coordinator.dismissPrompt() }
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 340, height: 96)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var subtitle: String {
        if let app = coordinator.prompt?.app?.name { return "\(app) is using your microphone" }
        return "A meeting seems to be starting"
    }
}
