import XCTest
@testable import Oat

final class NoteBlocksTests: XCTestCase {
    func testParsesHeadingsBulletsTodosAndNumbers() {
        let markdown = """
        # Weekly sync

        ## Updates
        - **Sam**: search works
          - on 10k meetings
        * Priya is blocked
        • Third style


        ### Action items
        - [ ] Send the keys
        - [x] Book the room
        1. First
        2) Second
        Plain line
        #hashtag stays text
        """
        XCTAssertEqual(NoteBlock.parse(markdown), [
            .heading(level: 1, text: "Weekly sync"),
            .gap,
            .heading(level: 2, text: "Updates"),
            .bullet(depth: 0, text: "**Sam**: search works"),
            .bullet(depth: 1, text: "on 10k meetings"),
            .bullet(depth: 0, text: "Priya is blocked"),
            .bullet(depth: 0, text: "Third style"),
            .gap,
            .heading(level: 3, text: "Action items"),
            .todo(depth: 0, text: "Send the keys", done: false),
            .todo(depth: 0, text: "Book the room", done: true),
            .numbered(depth: 0, number: "1", text: "First"),
            .numbered(depth: 0, number: "2", text: "Second"),
            .paragraph("Plain line"),
            .paragraph("#hashtag stays text")
        ])
    }

    func testTabsIndentAndBlankEdgesAreDropped() {
        XCTAssertEqual(NoteBlock.parse("\n\n\t- nested\n\n"), [.bullet(depth: 2, text: "nested")])
        XCTAssertEqual(NoteBlock.parse(""), [])
    }

    func testEdgeCasesStayParagraphs() {
        XCTAssertEqual(NoteBlock.parse("####### seven"), [.paragraph("####### seven")])
        XCTAssertEqual(NoteBlock.parse("12 apples"), [.paragraph("12 apples")])
        XCTAssertEqual(NoteBlock.parse("- [X] Caps"), [.todo(depth: 0, text: "Caps", done: true)])
    }
}
