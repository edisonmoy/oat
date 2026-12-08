import OatCore
import SwiftUI

/// Talk time, tone, action items and topics for one meeting.
struct InsightsView: View {
    let insight: MeetingInsight?

    var body: some View {
        if let insight {
            Form {
                Section("Talk time") {
                    if let ratio = insight.talkRatioMe {
                        ProgressView(value: ratio) {
                            Text("You spoke \(Int((ratio * 100).rounded()))% of the time")
                        }
                    }
                    LabeledContent("You", value: minutes(insight.talkSecondsMe))
                    LabeledContent("Others", value: minutes(insight.talkSecondsThem))
                }
                Section("Tone") {
                    let score = String(format: "%+.2f", insight.sentiment)
                    LabeledContent("Sentiment", value: "\(insight.sentimentLabel) (\(score))")
                }
                Section("Action items") {
                    if insight.actionItems.isEmpty {
                        Text("None found").foregroundStyle(.secondary)
                    }
                    ForEach(insight.actionItems, id: \.self) { item in
                        Label {
                            Text([item.owner, item.text].compactMap { $0 }.joined(separator: ": "))
                        } icon: {
                            Image(systemName: item.done ? "checkmark.square" : "square")
                        }
                    }
                }
                if !insight.topics.isEmpty {
                    Section("Topics") {
                        Text(insight.topics.joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No insights yet", systemImage: "chart.bar",
                                   description: Text("They're computed after the meeting is processed."))
        }
    }

    private func minutes(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds)) s" : "\(Int((seconds / 60).rounded())) min"
    }
}
