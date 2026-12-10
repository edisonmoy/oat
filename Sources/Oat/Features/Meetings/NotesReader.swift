import SwiftUI

/// Notes as formatted text for reading: headings, bullets and to-dos laid out
/// like a document. Double-click (or Edit) switches to the Markdown editor.
struct NotesReader: View {
    let markdown: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(NoteBlock.parse(markdown).enumerated()), id: \.offset) { _, block in
                    row(block)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 32)
            .padding(.top, 6)
            .padding(.bottom, 110)
            .frame(maxWidth: OatLayout.column, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func row(_ block: NoteBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(.system(size: level == 1 ? 21 : level == 2 ? 17 : 15, weight: .semibold))
                .overlay(alignment: .leading) {
                    Text("#").font(.system(size: 15)).foregroundStyle(.quaternary).offset(x: -22)
                }
                .padding(.top, 14)
                .padding(.bottom, 2)
        case .bullet(let depth, let text):
            item(depth: depth, marker: Text(depth == 0 ? "•" : "◦").foregroundStyle(.secondary), text: text)
        case .todo(let depth, let text, let done):
            item(depth: depth,
                 marker: Text(Image(systemName: done ? "checkmark.square.fill" : "square"))
                    .foregroundStyle(done ? Color.oat : Color.secondary),
                 text: text, faded: done)
        case .numbered(let depth, let number, let text):
            item(depth: depth, marker: Text("\(number).").foregroundStyle(.secondary).monospacedDigit(), text: text)
        case .paragraph(let text):
            Text(Self.inline(text)).font(.system(size: 15)).lineSpacing(4)
        case .gap:
            Spacer().frame(height: 4)
        }
    }

    private func item(depth: Int, marker: Text, text: String, faded: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            marker.frame(width: 16, alignment: .center)
            Text(Self.inline(text))
                .lineSpacing(4)
                .foregroundStyle(faded ? .secondary : .primary)
                .strikethrough(faded, color: .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 15))
        .padding(.leading, CGFloat(depth) * 26 + 6)
    }

    /// **bold**, *italic*, `code` and links inside a line.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The notes area of a meeting: your notes in an editor, or enhanced notes
/// formatted for reading with an Edit switch.
struct NotesBody: View {
    @Binding var rawNote: String
    @Binding var enhancedNote: String
    @Binding var editingEnhanced: Bool
    let showsEnhanced: Bool

    var body: some View {
        if showsEnhanced && !editingEnhanced {
            NotesReader(markdown: enhancedNote)
                .onTapGesture(count: 2) { editingEnhanced = true }
                .overlay(alignment: .topTrailing) { editToggle }
        } else {
            Group {
                if showsEnhanced {
                    TextEditor(text: $enhancedNote)
                } else {
                    TextEditor(text: $rawNote)
                        .overlay(alignment: .topLeading) {
                            if rawNote.isEmpty {
                                Text("Write notes… After the call, Oat turns them and the transcript into full notes.")
                                    .foregroundStyle(.tertiary)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                }
            }
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .padding(.horizontal, 27)
            .padding(.bottom, 80)
            .frame(maxWidth: OatLayout.column)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if showsEnhanced { editToggle }
            }
        }
    }

    /// Switches enhanced notes between reading and editing their Markdown.
    private var editToggle: some View {
        Button(editingEnhanced ? "Done" : "Edit") { editingEnhanced.toggle() }
            .buttonStyle(.pill)
            .controlSize(.small)
            .padding(.trailing, 24)
            .help(editingEnhanced ? "Show formatted notes" : "Edit these notes (or double-click them)")
    }
}
