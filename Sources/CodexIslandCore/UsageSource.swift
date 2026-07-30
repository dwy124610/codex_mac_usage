import Foundation

public enum UsageSource: String, Codable, Sendable, CaseIterable {
    case codex
    case opencode
    case grok

    /// Sources visible in the App UI (excludes Grok).
    public static var appVisible: [UsageSource] { [.codex, .opencode] }

    public var shortLabel: String {
        switch self {
        case .codex: "C"
        case .opencode: "O"
        case .grok: "G"
        }
    }
}
