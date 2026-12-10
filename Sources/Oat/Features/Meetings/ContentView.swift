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

    @State private var page = Page.home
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
            .toolbarBackground(Color.oatPaper, for: .windowToolbar)
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search meetings")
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
                        .labelStyle(.titleAndIcon)
                }
                .help("New note (⌘N)")
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                SidebarItem(title: "Home", symbol: "house", selected: page == .home) { select(.home) }
                SidebarItem(title: "People", symbol: "person.2", selected: page == .people) { select(.people) }
                SidebarItem(title: "Chat", symbol: "bubble.left", selected: page == .chat) { select(.chat) }
                SidebarItem(title: "Connect", symbol: "square.grid.2x2", selected: page == .connect) { select(.connect) }

                if let active = recording.active {
                    sidebarHeading("Recording")
                    SidebarItem(title: active.title, symbol: "record.circle.fill", tint: .red,
                                selected: path == [active.meetingId]) { path = [active.meetingId] }
                }

                HStack {
                    sidebarHeading("Folders")
                    Spacer()
                    Button {
                        newFolderName = ""
                        creatingFolder = true
                    } label: {
                        Image(systemName: "plus").font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("New folder")
                    .padding(.top, 16)
                    .padding(.trailing, 10)
                }
                ForEach(env.folders) { folder in
                    SidebarItem(title: folder.name, symbol: "folder", selected: page == .folder(folder.id ?? 0)) {
                        select(.folder(folder.id ?? 0))
                    }
                    .contextMenu {
                        Button("Delete folder", role: .destructive) {
                            if activeFolder?.id == folder.id { select(.home) }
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
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .oatCard(radius: 8)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
        }
        .background(Color.oatSidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { accountRow }
    }

    private func sidebarHeading(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }

    /// Picking a place in the sidebar closes any open meeting.
    private func select(_ newPage: Page) {
        page = newPage
        path = []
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
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.oatSidebar)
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
        switch page {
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

/// A place in the sidebar: an icon and a name, quietly highlighted when picked.
private struct SidebarItem: View {
    let title: String
    let symbol: String
    var tint: Color?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(tint ?? (selected ? Color.primary : Color.secondary))
                    .frame(width: 20)
                Text(title).font(.system(size: 14)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.oatSelected : hovering ? Color.oatSelected.opacity(0.5) : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
