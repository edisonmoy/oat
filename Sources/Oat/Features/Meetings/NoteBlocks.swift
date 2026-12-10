import Foundation

/// A line of notes as shown when reading: Markdown headings, bullets,
/// to-dos and numbered items, each with its indent level.
enum NoteBlock: Equatable {
    case heading(level: Int, text: String)
    case bullet(depth: Int, text: String)
    case todo(depth: Int, text: String, done: Bool)
    case numbered(depth: Int, number: String, text: String)
    case paragraph(String)
    /// A blank line between blocks (runs of blank lines count once).
    case gap

    /// Splits Markdown notes into blocks. Inline styling (**bold**, links)
    /// stays in the text for the view to render.
    static func parse(_ markdown: String) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                if let last = blocks.last, last != .gap { blocks.append(.gap) }
                continue
            }
            let depth = (line.prefix { $0 == " " }.count) / 2
            blocks.append(block(text, depth: depth))
        }
        if blocks.last == .gap { blocks.removeLast() }
        return blocks
    }

    private static func block(_ text: String, depth: Int) -> NoteBlock {
        let hashes = text.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), text.dropFirst(hashes).first == " " {
            return .heading(level: hashes, text: String(text.dropFirst(hashes + 1)))
        }
        for marker in ["- ", "* ", "• "] where text.hasPrefix(marker) {
            let rest = String(text.dropFirst(marker.count))
            let lower = rest.lowercased()
            if lower.hasPrefix("[ ] ") || lower.hasPrefix("[x] ") {
                return .todo(depth: depth, text: String(rest.dropFirst(4)), done: lower.hasPrefix("[x]"))
            }
            return .bullet(depth: depth, text: rest)
        }
        let digits = text.prefix { $0.isNumber }
        let afterDigits = text.dropFirst(digits.count)
        if !digits.isEmpty, afterDigits.hasPrefix(". ") || afterDigits.hasPrefix(") ") {
            return .numbered(depth: depth, number: String(digits), text: String(afterDigits.dropFirst(2)))
        }
        return .paragraph(text)
    }
}
