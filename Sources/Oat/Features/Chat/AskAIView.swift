import OatCore
import SwiftUI

/// What to do when a chat opens: ask a question or run a recipe.
enum ChatRequest: Hashable {
    case question(String)
    case recipe(Template)
}

/// Chat about all meetings (the Chat page) or one meeting (its side panel).
/// Empty, the page greets you with a large composer and your recipes; once
/// you ask, it becomes a conversation with the composer pinned below.
struct AskAIView: View {
    @StateObject var viewModel: ChatViewModel
    /// The full page (Chat); off in a meeting's narrow side panel.
    var showsHeader = true
    /// Sent once when the view appears (from an Ask bar).
    var initialRequest: ChatRequest?

    @State private var input = ""
    @State private var handledInitial = false
    @FocusState private var focused: Bool

    private var isEmpty: Bool { viewModel.messages.isEmpty && !viewModel.isStreaming }

    var body: some View {
        Group {
            if showsHeader && isEmpty {
                greeting
            } else {
                conversation
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(showsHeader ? Color.oatPaper : Color.clear)
        .onAppear {
            focused = true
            guard !handledInitial, let initialRequest else { return }
            handledInitial = true
            switch initialRequest {
            case .question(let text): viewModel.send(text)
            case .recipe(let recipe): viewModel.run(recipe)
            }
        }
    }

    // MARK: - Empty page

    private var greeting: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(greetingTitle)
                    .font(.oatDisplay(36))
                VStack(alignment: .leading, spacing: 10) {
                    composer(minLines: 2)
                        .padding(16)
                        .background(Color.oatCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(focused ? Color.oat.opacity(0.45) : Color.oatHairline, lineWidth: focused ? 1.5 : 1)
                        )
                        .shadow(color: .black.opacity(0.04), radius: 10, y: 3)
                    if let error = viewModel.error {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
                if !viewModel.recipes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recipes").font(.callout).foregroundStyle(.secondary)
                        FlowLayout(spacing: 8) {
                            ForEach(viewModel.recipes) { recipe in
                                Button { viewModel.run(recipe) } label: {
                                    Label(recipe.name, systemImage: "wand.and.stars")
                                }
                                .buttonStyle(.pill)
                                .help(recipe.systemPrompt)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 120)
            .padding(.bottom, 40)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var greetingTitle: String {
        switch viewModel.scope {
        case .meeting(let meeting): return "Ask about \(meeting.title)"
        case .folder(let folder): return "Ask about \(folder.name)"
        case .global:
            if let name = Agenda.firstName(NSFullUserName()) { return "Hi \(name), ask anything" }
            return "Ask anything"
        }
    }

    // MARK: - Conversation

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(viewModel.messages) { msg in
                            ChatMessageView(role: msg.role, content: msg.content).id(msg.id)
                        }
                        if viewModel.isStreaming {
                            if viewModel.streamingContent.isEmpty {
                                ProgressView().controlSize(.small).id("streaming")
                            } else {
                                ChatMessageView(role: "assistant", content: viewModel.streamingContent).id("streaming")
                            }
                        }
                        if let err = viewModel.error {
                            Text(err).font(.callout).foregroundStyle(.red)
                        }
                    }
                    .padding(.horizontal, showsHeader ? 32 : 14)
                    .padding(.vertical, showsHeader ? 28 : 14)
                    .frame(maxWidth: showsHeader ? 720 : .infinity)
                    .frame(maxWidth: .infinity)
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

            VStack(spacing: 8) {
                if !viewModel.recipes.isEmpty && !showsHeader {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(viewModel.recipes) { recipe in
                                Button(recipe.name) { viewModel.run(recipe) }
                                    .buttonStyle(.pill)
                                    .controlSize(.small)
                                    .help(recipe.systemPrompt)
                            }
                        }
                    }
                    .disabled(viewModel.isStreaming)
                }
                HStack(alignment: .bottom) {
                    composer(minLines: 1)
                    if !viewModel.messages.isEmpty {
                        Button { viewModel.clear() } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Clear this conversation")
                            .padding(.bottom, 4)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 10)
                .padding(.vertical, 10)
                .background(Color.oatCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.oatHairline))
                .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            }
            .padding(.horizontal, showsHeader ? 32 : 10)
            .padding(.bottom, showsHeader ? 20 : 10)
            .padding(.top, 6)
            .frame(maxWidth: showsHeader ? 720 : .infinity)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Composer

    private func composer(minLines: Int) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $input, axis: .vertical)
                .lineLimit(minLines...6)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .focusEffectDisabled()
                .onSubmit { submit() }

            Button(action: submit) {
                Image(systemName: viewModel.isStreaming ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(input.isEmpty && !viewModel.isStreaming ? Color.secondary.opacity(0.5) : Color.oat)
            }
            .buttonStyle(.plain)
            .disabled(input.isEmpty && !viewModel.isStreaming)
        }
    }

    private var placeholder: String {
        if case .meeting = viewModel.scope { return "Ask about this meeting…" }
        return "What topics came up?"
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

/// Your messages in a card on the right; Oat's answers as plain Markdown text.
private struct ChatMessageView: View {
    let role: String
    let content: String

    var body: some View {
        if role == ChatMessage.Role.user.rawValue {
            HStack {
                Spacer(minLength: 60)
                Text(content)
                    .lineLimit(8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .oatCard(radius: 16)
                    .textSelection(.enabled)
            }
        } else {
            Text(Self.markdown(content))
                .font(.system(size: 14))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Lays chips out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += (rows[last].indices.isEmpty ? 0 : spacing) + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(index)
        }
        return rows
    }
}
