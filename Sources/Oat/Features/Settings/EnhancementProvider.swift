import Foundation

/// Where notes are written and Ask AI runs.
enum EnhancementProvider: String, CaseIterable, Identifiable {
    case cloud
    case local

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cloud: return "Claude — best quality"
        case .local: return "On this Mac (Apple Intelligence) — nothing leaves your Mac"
        }
    }
}
