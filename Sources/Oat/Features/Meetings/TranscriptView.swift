import OatCore
import SwiftUI

/// One line of the transcript as shown: consecutive segments from the same
/// speaker are joined (`TranscriptFormatter`).
struct TranscriptView: View {
    let lines: [DialogueLine]
    var live = false

    init(segments: [TranscriptSegmentRecord]) {
        lines = TranscriptFormatter.lines(segments)
    }

    init(liveSegments: [TranscriptSegment]) {
        lines = TranscriptFormatter.lines(liveSegments)
        live = true
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if live {
                        Label("Live — rough; the final transcript is made after the call",
                              systemImage: "dot.radiowaves.left.and.right")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, Self.gutter)
                            .padding(.bottom, 8)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let startsTurn = index == 0 || lines[index - 1].speaker != line.speaker
                        TranscriptLine(line: line, startsTurn: startsTurn, live: live)
                            .padding(.top, startsTurn && index > 0 ? 12 : 0)
                            .id(index)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 8)
                .padding(.bottom, 110)
                .frame(maxWidth: OatLayout.column + Self.gutter)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: lines.count) { _, count in
                guard live, count > 0 else { return }
                withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
    }

    /// Room on the left for timestamps.
    static let gutter: CGFloat = 56
}

/// A speaker's name (at the start of a turn) over a tinted bubble, with the
/// time in the left gutter.
private struct TranscriptLine: View {
    let line: DialogueLine
    let startsTurn: Bool
    let live: Bool

    private var isMe: Bool { line.speaker == Speaker.me }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if startsTurn {
                Text(Speaker.displayName(line.speaker))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isMe ? Color.oatMeText : Color.oatThemText)
                    .padding(.leading, TranscriptView.gutter)
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(startsTurn ? TranscriptFormatter.timestamp(line.start) : "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: TranscriptView.gutter, alignment: .leading)
                Text(line.text)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(live ? .secondary : .primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(isMe ? Color.oatMeBubble : Color.oatThemBubble,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer(minLength: 40)
            }
        }
    }
}

/// Two bars showing mic and system audio levels (0–1).
struct AudioLevelView: View {
    let micLevel: Float
    let systemLevel: Float

    var body: some View {
        HStack(spacing: 4) {
            LevelBar(label: "Me", level: micLevel, color: .oat)
            LevelBar(label: "Them", level: systemLevel, color: .oatThemText)
        }
        .frame(height: 16)
    }
}

private struct LevelBar: View {
    let label: String
    let level: Float
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 2).fill(color)
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, level))))
                }
            }
        }
    }
}
