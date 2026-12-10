import AppKit
import OatCore
import SwiftUI

/// The main window: a sidebar of places (Home, People, Chat, Connect and
/// folders) and the page for the one picked. A meeting opens on top of its
/// page, with a back button.
struct ContentView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var recording: RecordingCoordinator

    enum Page: Hashable {
        case home
        case folder(Int64)
        case people
        case chat
        case connect
    }

    @State private var page: Page? = .home
    @State private var path: [Int64] = []
    @State private var searchText = ""
    @State private var chatRequest: ChatRequest?
    @State private var chatSession = UUID()
    @State private var creatingFolder = false
    @State private var newFolderName = ""
    @FocusState private var folderFieldFocused: Bool

    private var activeFolder: Folder? {
        guard case .folder(let id) = page else { return nil }
        return env.folders.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            NavigationStack(path: $path) {
                pageView
                    .navigationDestination(for: Int64.self) { id in meetingPage(id) }
            }
            .safeAreaInset(edge: .top, spacing: 0) { migrationNotice }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search meetings")
        // Pages carry their own large titles.
        .toolbar(removing: .title)
        .onChange(of: searchText) { _, text in
            guard !text.isEmpty else { return }
            if page != .home, activeFolder == nil { page = .home }
            path = []
        }
        .onChange(of: env.pendingSelection) { _, newValue in
            guard let newValue else { return }
            if page == .chat || page == .connect { page = .home }
            path = [newValue]
            env.pendingSelection = nil
        }
        .onAppear(perform: openScreenshotPage)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: newNote) {
                    Label("New note", systemImage: "plus")
                }
                .help("New note (⌘N)")
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: pageSelection) {
            SwiftUI.Section {
                Label("Home", systemImage: "house").tag(Page.home)
                Label("People", systemImage: "person.2").tag(Page.people)
                Label("Chat", systemImage: "bubble.left").tag(Page.chat)
                Label("Connect", systemImage: "square.grid.2x2").tag(Page.connect)
            }

            if let active = recording.active {
                SwiftUI.Section("Recording") {
                    Button { path = [active.meetingId] } label: {
                        HStack(spacing: 8) {
                            Circle().fill(.red).frame(width: 7, height: 7)
                            Text(active.title).lineLimit(1)
                            Spacer()
                            TimelineView(.periodic(from: active.startedAt, by: 1)) { context in
                                Text(Duration.seconds(context.date.timeIntervalSince(active.startedAt)),
                                     format: .time(pattern: .minuteSecond))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            SwiftUI.Section {
                ForEach(env.folders) { folder in
                    Label(folder.name, systemImage: "folder")
                        .tag(Page.folder(folder.id ?? 0))
                        .contextMenu {
                            Button("Delete folder", role: .destructive) {
                                if activeFolder?.id == folder.id { pageSelection.wrappedValue = .home }
                                env.deleteFolder(folder)
                            }
                        }
                }
                if creatingFolder {
                    TextField("Folder name", text: $newFolderName)
                        .textFieldStyle(.plain)
                        .focused($folderFieldFocused)
                        .onSubmit(createFolder)
                        .onExitCommand { creatingFolder = false }
                        .onAppear { folderFieldFocused = true }
                }
            } header: {
                HStack {
                    Text("Folders")
                    Spacer()
                    Button {
                        newFolderName = ""
                        creatingFolder = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("New folder")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { accountRow }
    }

    /// Picking a place in the sidebar closes any open meeting.
    private var pageSelection: Binding<Page?> {
        Binding(get: { page }, set: { newValue in
            page = newValue
            path = []
        })
    }

    /// Who you are and Settings, at the bottom of the sidebar.
    private var accountRow: some View {
        let name = NSFullUserName()
        return HStack(spacing: 10) {
            Circle()
                .fill(Color.oat.opacity(0.18))
                .overlay(Text(initials(name)).font(.caption.weight(.semibold)).foregroundStyle(Color.oat))
                .frame(width: 26, height: 26)
            Text(name.isEmpty ? "Oat" : name).lineLimit(1)
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func initials(_ name: String) -> String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { env.createFolder(name: name) }
        creatingFolder = false
    }

    // MARK: - Pages

    @ViewBuilder
    private var pageView: some View {
        switch page ?? .home {
        case .home, .folder:
            HomeView(folder: activeFolder, searchText: searchText, open: { path = [$0] }, ask: openChat)
        case .people:
            PeopleView { id in path = [id] }
                .background(Color.oatPaper)
        case .chat:
            AskAIView(viewModel: ChatViewModel(scope: .global, env: env), initialRequest: chatRequest)
                .id(chatSession)
        case .connect:
            ConnectView()
        }
    }

    @ViewBuilder
    private func meetingPage(_ id: Int64) -> some View {
        if let meeting = env.meetings.first(where: { $0.id == id }) {
            MeetingDetailView(meeting: meeting)
                .id(meeting.id)
        } else {
            ContentUnavailableView("This meeting was deleted", systemImage: "doc.text")
        }
    }

    @ViewBuilder
    private var migrationNotice: some View {
        if let notice = env.migrationNotice {
            HStack {
                Label(notice, systemImage: "info.circle").font(.callout)
                Spacer()
                Button("Dismiss") { env.migrationNotice = nil }.controlSize(.small)
            }
            .padding(10)
            .background(.bar)
        }
    }

    // MARK: - Actions

    private func openScreenshotPage() {
        switch Screenshot.page {
        case "chat": page = .chat
        case "connect": page = .connect
        case "people": page = .people
        case "meeting", "transcript":
            if let id = env.meetings.first(where: { $0.meetingStatus == .ready })?.id { path = [id] }
        default: break
        }
    }

    private func openChat(_ request: ChatRequest) {
        chatRequest = request
        chatSession = UUID()
        page = .chat
    }

    private func newNote() {
        guard let meeting = env.createMeeting(), let id = meeting.id else { return }
        if let folder = activeFolder { env.assignMeeting(meeting, folderID: folder.id) }
        if page == .chat || page == .connect || page == .people { page = .home }
        path = [id]
    }
}
