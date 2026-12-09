import AppKit
import OatCore

/// Saves a meeting to ~/Downloads and shows it in Finder. No save dialog:
/// the result comes back as a message for the toast.
@MainActor
struct ExportCoordinator {
    enum Format { case markdown, pdf }

    func export(meeting: Meeting, env: AppEnvironment, as format: Format,
                to folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]) -> String {
        guard let meetingId = meeting.id else { return "Nothing to export." }
        let svc = ExportService()
        let markdown = svc.markdownExport(
            meeting: meeting,
            rawNote: try? env.noteRepository.rawNote(for: meetingId),
            enhancedNote: try? env.noteRepository.enhancedNote(for: meetingId),
            transcript: (try? env.transcriptRepository.forMeeting(meetingId)) ?? [],
            attendees: (try? env.attendeeRepository.forMeeting(meetingId)) ?? [])

        let url = Self.freeURL(in: folder, name: Self.fileName(meeting.title), ext: format == .pdf ? "pdf" : "md")
        do {
            switch format {
            case .markdown: try markdown.write(to: url, atomically: true, encoding: .utf8)
            case .pdf: try svc.pdfExport(markdown: markdown).write(to: url)
            }
        } catch {
            return "Couldn't save: \(error.localizedDescription)"
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return "Saved \(url.lastPathComponent) to \(folder.lastPathComponent)"
    }

    /// A title safe to use as a file name.
    static func fileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Meeting" : cleaned
    }

    /// "Name.md", or "Name 2.md" if that exists, and so on.
    static func freeURL(in folder: URL, name: String, ext: String) -> URL {
        var url = folder.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
