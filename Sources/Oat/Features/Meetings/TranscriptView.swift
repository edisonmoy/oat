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
                LazyVStack(alignment: .leading, spacing: 8) {
                    if live {
                        Label("Live — rough; the final transcript is made after the call",
                              systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Speaker.displayName(line.speaker))
                                .font(.caption.bold())
                                .foregroundStyle(line.speaker == Speaker.me ? Color.accentColor : .secondary)
                                .frame(width: 40, alignment: .trailing)
                            Text(line.text)
                                .font(.callout)
                                .foregroundStyle(live ? .secondary : .primary)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                            Text(TranscriptFormatter.timestamp(line.start))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .id(index)
                    }
                }
                .padding()
            }
            .onChange(of: lines.count) { _, count in
                guard live, count > 0 else { return }
                withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) }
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
            LevelBar(label: "Me", level: micLevel, color: .accentColor)
            LevelBar(label: "Them", level: systemLevel, color: .orange)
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
