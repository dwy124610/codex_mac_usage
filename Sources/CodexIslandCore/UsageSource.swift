import Foundation

public enum UsageSource: String, Codable, Sendable, CaseIterable {
    case codex
    case opencode
    case grok

    public var shortLabel: String {
        switch self {
        case .codex: "C"
        case .opencode: "O"
        case .grok: "G"
        }
    }
}
