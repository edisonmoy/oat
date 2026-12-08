import Foundation
import OatCore

/// The public page for a shared meeting: notes first, transcript folded away.
/// A small, safe Markdown subset (headings, lists, checkboxes, bold), with
/// everything HTML-escaped.
public enum SharePage {
    public static func html(_ snapshot: MeetingSnapshot) -> String {
        let date = DateFormatter.localizedString(from: snapshot.startedAt, dateStyle: .long, timeStyle: .short)
        let names = snapshot.attendees.map(\.name).joined(separator: ", ")
        let people = names.isEmpty ? "" : " · " + escape(names)
        let notes = snapshot.enhancedNotes?.isEmpty == false ? snapshot.enhancedNotes ?? "" : snapshot.rawNotes
        let transcript = snapshot.transcript.map { line in
            "<p><b>\(escape(Speaker.displayName(line.speaker)))</b> "
                + "<span class=\"t\">\(TranscriptFormatter.timestamp(line.start))</span> \(escape(line.text))</p>"
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="robots" content="noindex">
        <title>\(escape(snapshot.title))</title>
        <style>
        body{font:16px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;
              max-width:720px;margin:40px auto;padding:0 20px;color:#1d1d1f}
        h1{font-size:28px;margin-bottom:4px}.meta{color:#6e6e73;margin-bottom:28px}
        h2{font-size:20px;margin-top:28px}h3{font-size:17px}li{margin:4px 0}
        details{margin-top:36px;border-top:1px solid #e5e5ea;padding-top:16px}.t{color:#8e8e93;font-size:13px}
        @media (prefers-color-scheme: dark){body{background:#1c1c1e;color:#f2f2f7}.meta,.t{color:#98989d}}
        </style></head><body>
        <h1>\(escape(snapshot.title))</h1>
        <div class="meta">\(escape(date))\(people)</div>
        \(markdown(notes))
        \(transcript.isEmpty ? "" : "<details><summary>Transcript</summary>\n\(transcript)\n</details>")
        </body></html>
        """
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Escapes, then turns **bold** into <b>.
    static func inline(_ text: String) -> String {
        let parts = escape(text).components(separatedBy: "**")
        return parts.enumerated().map { $0.offset % 2 == 1 && $0.offset < parts.count - 1 ? "<b>\($0.element)</b>" : $0.element }
            .joined()
    }

    static func markdown(_ text: String) -> String {
        var html: [String] = []
        var inList = false
        func closeList() {
            if inList { html.append("</ul>") }
            inList = false
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                closeList()
                continue
            }
            if let level = headingLevel(line) {
                closeList()
                let tag = "h\(min(level + 1, 4))"
                html.append("<\(tag)>\(inline(String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))</\(tag)>")
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                if !inList { html.append("<ul>") }
                inList = true
                var item = String(line.dropFirst(2))
                var box = ""
                if item.hasPrefix("[ ] ") || item.lowercased().hasPrefix("[x] ") {
                    box = item.hasPrefix("[ ] ") ? "☐ " : "☑ "
                    item = String(item.dropFirst(4))
                }
                html.append("<li>\(box)\(inline(item))</li>")
            } else {
                closeList()
                html.append("<p>\(inline(line))</p>")
            }
        }
        closeList()
        return html.joined(separator: "\n")
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }
}
