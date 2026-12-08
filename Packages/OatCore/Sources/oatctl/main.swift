// oatctl: inspect and manage Oat's data from the command line.
//
//   oatctl stats                      where the data is, counts, storage
//   oatctl list [--limit N]           recent meetings
//   oatctl show <id>                  one meeting as Markdown
//   oatctl export <id>                one meeting as JSON (MeetingSnapshot)
//   oatctl import <file.json>         add or update a meeting from JSON
//   oatctl analyze [<id>]             recompute insights (all meetings if no id)
//   oatctl push <id> --markdown <dir> | --slack <webhook-url> | --webhook <url> [--token T]
//                    | --notion <parent-id-or-url> (token in NOTION_TOKEN)
//   oatctl sync --server <url>        upload changed meetings to an Oat cloud server
//                                     (token in OAT_CLOUD_TOKEN)
//   oatctl seed-demo                  add four sample meetings
//
// Every command accepts --db <path>; OAT_HOME also moves the whole data root.

import Foundation
import OatCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("oatctl: " + message + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
func take(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { fail("\(name) needs a value") }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

let dbOption = take("--db")
let root = dbOption.map {
    URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).deletingLastPathComponent()
} ?? OatPaths.root()
let dbURL = dbOption.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? OatPaths.databaseURL(root: root)

guard let command = args.first else {
    print("usage: oatctl <stats|list|show|export|import|analyze|push|sync|seed-demo> [--db path]")
    exit(2)
}
args.removeFirst()

func openDB() -> AppDatabase {
    do { return try AppDatabase.openShared(at: dbURL) } catch { fail("\(error)") }
}

func meetingId() -> Int64 {
    guard let raw = args.first, let id = Int64(raw) else { fail("\(command) needs a meeting id") }
    args.removeFirst()
    return id
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = MeetingSnapshot.encoder
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(data: (try? encoder.encode(value)) ?? Data(), encoding: .utf8) ?? "")
}

switch command {
case "stats":
    let db = openDB()
    let meetings = (try? MeetingRepository(database: db).all()) ?? []
    let bytes = (try? RecordingRepository(database: db).totalSize()) ?? 0
    print("Data root:  \(root.path)")
    print("Database:   \(dbURL.path)")
    print("Meetings:   \(meetings.count)")
    for status in MeetingStatus.allCases {
        let n = meetings.filter { $0.meetingStatus == status }.count
        if n > 0 { print("  \(status.rawValue): \(n)") }
    }
    print("Audio:      \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
    print("Unsynced:   \((try? MeetingRepository(database: db).needingSync().count) ?? 0)")

case "list":
    let limit = Int(take("--limit") ?? "") ?? 20
    let list = (try? MeetingLibrary(database: openDB()).list(MeetingFilter(limit: limit))) ?? []
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    for m in list {
        let flags = [m.hasTranscript ? "T" : "-", m.hasEnhancedNotes ? "N" : "-", m.hasRecording ? "A" : "-"].joined()
        let idColumn = String(m.id).padding(toLength: 5, withPad: " ", startingAt: 0)
        print("\(idColumn) \(formatter.string(from: m.startedAt))  \(flags)  \(m.title)")
    }

case "show":
    let db = openDB()
    let id = meetingId()
    do { print(try MeetingSnapshot.load(meetingId: id, from: db).markdown) } catch { fail("\(error)") }

case "export":
    let db = openDB()
    let id = meetingId()
    do { printJSON(try MeetingSnapshot.load(meetingId: id, from: db)) } catch { fail("\(error)") }

case "import":
    guard let path = args.first else { fail("import needs a JSON file") }
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let snapshot = try MeetingSnapshot.decoder.decode(MeetingSnapshot.self, from: data)
        let id = try snapshot.upsert(into: openDB())
        print("Imported \"\(snapshot.title)\" as meeting \(id)")
    } catch { fail("\(error)") }

case "analyze":
    let db = openDB()
    let ids = args.first.flatMap(Int64.init).map { [$0] } ?? ((try? MeetingRepository(database: db).all().compactMap(\.id)) ?? [])
    for id in ids {
        let segments = (try? TranscriptRepository(database: db).forMeeting(id)) ?? []
        let notes = NoteRepository(database: db)
        let raw = (try? notes.note(for: id, kind: .raw)?.contentMarkdown) ?? ""
        let enhanced = try? notes.enhancedNote(for: id)?.contentMarkdown
        let insight = InsightAnalyzer.analyze(meetingId: id, segments: segments, rawNotes: raw, enhancedNotes: enhanced)
        do { try InsightRepository(database: db).save(insight) } catch { fail("\(error)") }
        let score = String(format: "%.2f", insight.sentiment)
        print("\(id): sentiment \(score) (\(insight.sentimentLabel)), \(insight.openActionItems) open action items")
    }

case "push":
    let db = openDB()
    let id = meetingId()
    var targets: [any OutputTarget] = []
    if let dir = take("--markdown") { targets.append(MarkdownFolderOutput(directory: URL(fileURLWithPath: dir))) }
    if let url = take("--slack").flatMap(URL.init(string:)) { targets.append(SlackWebhookOutput(webhookURL: url)) }
    let token = take("--token")
    if let url = take("--webhook").flatMap(URL.init(string:)) { targets.append(WebhookOutput(url: url, bearerToken: token)) }
    if let parent = take("--notion") {
        let base = take("--notion-api").flatMap(URL.init(string:)) ?? URL(string: "https://api.notion.com")!
        let token = ProcessInfo.processInfo.environment["NOTION_TOKEN"] ?? ""
        targets.append(NotionOutput(token: token, parent: parent, baseURL: base))
    }
    guard !targets.isEmpty else { fail("push needs --markdown, --slack, --webhook or --notion") }
    do {
        let snapshot = try MeetingSnapshot.load(meetingId: id, from: db)
        let dispatcher = OutputDispatcher(targets: targets, log: OutputLogRepository(database: db))
        let results = await dispatcher.push(meetingId: id, snapshot: snapshot)
        var failed = false
        for r in results {
            print("\(r.target): \(r.status)\(r.url.map { " → \($0)" } ?? "")\(r.detail.map { " (\($0))" } ?? "")")
            failed = failed || r.status != OutputLog.Status.ok.rawValue
        }
        exit(failed ? 1 : 0)
    } catch { fail("\(error)") }

case "sync":
    guard let server = take("--server").flatMap(URL.init(string:)) else { fail("sync needs --server <url>") }
    guard let token = ProcessInfo.processInfo.environment["OAT_CLOUD_TOKEN"], !token.isEmpty else {
        fail("set OAT_CLOUD_TOKEN to your Oat cloud token")
    }
    let db = openDB()
    do {
        let report = try await SyncClient(server: server, token: token, database: db).syncChanged()
        print("Uploaded \(report.uploaded) meeting(s)\(report.failed.isEmpty ? "" : ", \(report.failed.count) failed")")
        for (id, error) in report.failed { print("  \(id): \(error)") }
        exit(report.failed.isEmpty ? 0 : 1)
    } catch { fail("\(error)") }

case "seed-demo":
    do {
        let ids = try DemoData.seed(into: openDB(), root: root)
        print("Added demo meetings: \(ids.map(String.init).joined(separator: ", "))")
    } catch { fail("\(error)") }

default:
    fail("unknown command \(command)")
}
