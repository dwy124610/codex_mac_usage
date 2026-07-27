import Foundation

public enum UsageSource: String, Codable, Sendable, CaseIterable {
    case codex
    case opencode

    public var shortLabel: String {
        switch self {
        case .codex: "C"
        case .opencode: "O"
        }
    }
}
