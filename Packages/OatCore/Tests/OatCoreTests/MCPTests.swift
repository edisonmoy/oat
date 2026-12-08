import Foundation
import MCP
@testable import OatCore
@testable import OatMCP
import XCTest

final class MCPTests: XCTestCase {
    var root: URL!
    var database: AppDatabase!
    var service: OatMCPService!
    var ids: [Int64] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("oat-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = try AppDatabase.openShared(at: OatPaths.databaseURL(root: root))
        ids = try DemoData.seed(into: database, root: root)
        service = OatMCPService(database: database, root: root)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func object(_ result: CallTool.Result, file: StaticString = #filePath, line: UInt = #line) -> [String: Value]? {
        guard case .object(let dict)? = result.structuredContent else {
            XCTFail("structured content must be a JSON object, got \(String(describing: result.structuredContent))", file: file, line: line)
            return nil
        }
        return dict
    }

    /// MCP requires structuredContent to be an object; strict clients reject arrays.
    func testEveryToolReturnsObjectStructuredContent() async {
        let id = Value.int(Int(ids[0]))
        let calls: [(String, [String: Value])] = [
            ("list_meetings", [:]), ("get_meeting", ["id": id]), ("get_transcript", ["id": id]),
            ("get_transcript", ["id": id, "format": "segments"]), ("search_meetings", ["query": "pilot"]),
            ("get_recording", ["id": id]), ("list_folders", [:]), ("list_people", [:]),
            ("list_companies", [:]), ("get_insights", ["id": id]), ("list_action_items", [:])
        ]
        XCTAssertEqual(Set(OatTools.definitions.map(\.name)), Set(calls.map(\.0)))
        for (name, args) in calls {
            let result = await service.call(name: name, arguments: args)
            XCTAssertNotEqual(result.isError, true, "\(name) failed: \(result.content)")
            XCTAssertNotNil(object(result), name)
        }
    }

    func testEmptyListsAreStillObjects() async throws {
        let meeting = try MeetingRepository(database: database).create(title: "Empty", startedAt: Date())
        let result = await service.call(name: "get_recording", arguments: ["id": .int(Int(meeting.id!))])
        XCTAssertEqual(object(result)?["recordings"], .array([]))
        let insights = await service.call(name: "get_insights", arguments: ["id": .int(Int(meeting.id!))])
        XCTAssertNotNil(object(insights))
    }

    func testErrorsAreToolErrorsNotProtocolErrors() async {
        for (name, args) in [("get_meeting", ["id": Value.int(9999)]), ("search_meetings", [:]),
                             ("list_meetings", ["from": .string("soon")]), ("nope", [:])] {
            let result = await service.call(name: name, arguments: args)
            XCTAssertEqual(result.isError, true, name)
        }
    }

    func testRecordingsRefusedWithoutRoot() async {
        let remote = OatMCPService(database: database, root: nil)
        let result = await remote.call(name: "get_recording", arguments: ["id": .int(Int(ids[0]))])
        XCTAssertEqual(result.isError, true)
    }

    func testTranscriptPaging() async {
        let first = await service.call(name: "get_transcript", arguments: ["id": .int(Int(ids[0])), "max_chars": .int(300)])
        guard let page = object(first), let next = page["next_from_seconds"]?.doubleValue ?? page["next_from_seconds"]?.intValue.map(Double.init) else {
            return XCTFail("expected next_from_seconds, got \(String(describing: first.structuredContent))")
        }
        XCTAssertEqual(page["truncated"], .bool(true))
        let second = await service.call(name: "get_transcript", arguments: ["id": .int(Int(ids[0])), "from_seconds": .double(next)])
        XCTAssertEqual(object(second)?["truncated"], .bool(false))
    }

    func testResourcesAndPrompts() throws {
        let list = try service.listResources()
        XCTAssertEqual(list.resources.count, 4)
        let read = try service.readResource(uri: "oat://meetings/\(ids[0])/transcript")
        XCTAssertTrue(read.contents.first?.text?.hasPrefix("[00:02] Me:") ?? false)
        XCTAssertNil(OatResources.parse("oat://other"))
        XCTAssertNil(OatResources.parse("oat://meetings/1/audio"))
        let prompt = try service.prompt(name: "prep_for_meeting", arguments: ["person": "dana"])
        XCTAssertEqual(prompt.messages.count, 1)
    }
}
