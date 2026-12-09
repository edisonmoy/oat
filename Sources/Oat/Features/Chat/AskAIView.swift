import OatCore
import SwiftUI

struct AskAIView: View {
    @StateObject var viewModel: ChatViewModel
    /// Off where the context is already on screen (the meeting's side pane).
    var showsHeader = true
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader || !viewModel.messages.isEmpty {
                HStack {
                    if showsHeader { Text(scopeTitle).font(.headline) }
                    Spacer()
                    Button("Clear") { viewModel.clear() }
                        .disabled(viewModel.messages.isEmpty && !viewModel.isStreaming)
                        .controlSize(.small)
                }
                .padding(showsHeader ? 16 : 8)

                Divider()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(viewModel.messages) { msg in
                            ChatBubble(role: msg.role, content: msg.content).id(msg.id)
                        }
                        if viewModel.isStreaming, !viewModel.streamingContent.isEmpty {
                            ChatBubble(role: "assistant", content: viewModel.streamingContent).id("streaming")
                        }
                    }
                    .padding()
                }
                .onChange(of: viewModel.messages.count) { _, _ in
                    if let last = viewModel.messages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                .onChange(of: viewModel.streamingContent) { _, _ in
                    proxy.scrollTo("streaming", anchor: .bottom)
                }
            }

            if !viewModel.recipes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(viewModel.recipes) { recipe in
                            Button(recipe.name) { viewModel.run(recipe) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(recipe.systemPrompt)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                }
                .disabled(viewModel.isStreaming)
            }

            if let err = viewModel.error {
                Text(err).font(.caption).foregroundStyle(.red).padding(.horizontal)
            }

            Divider()

            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { submit() }

                Button(action: submit) {
                    Image(systemName: viewModel.isStreaming ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(input.isEmpty && !viewModel.isStreaming ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(input.isEmpty && !viewModel.isStreaming)
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { focused = true }
    }

    private var placeholder: String {
        if case .meeting = viewModel.scope { return "Ask about this meeting…" }
        return "Ask about your meetings…"
    }

    private var scopeTitle: String {
        switch viewModel.scope {
        case .meeting(let m): return "Ask about: \(m.title)"
        case .folder(let f):  return "Ask: \(f.name)"
        case .global:         return "Ask across all meetings"
        }
    }

    private func submit() {
        if viewModel.isStreaming {
            viewModel.stopStream()
        } else {
            let text = input
            input = ""
            viewModel.send(text)
        }
    }
}

private struct ChatBubble: View {
    let role: String
    let content: String

    var body: some View {
        let isUser = role == ChatMessage.Role.user.rawValue
        HStack(alignment: .top) {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 2) {
                Text(isUser ? "You" : "Oat")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                Text(content)
                    .padding(10)
                    .background(isUser ? Color.accentColor : Color.secondary.opacity(0.12))
                    .foregroundStyle(isUser ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .textSelection(.enabled)
            }
            if !isUser { Spacer(minLength: 40) }
        }
    }
}
