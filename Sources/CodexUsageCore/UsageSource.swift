import Foundation

public enum UsageSource: String, Codable, Sendable, CaseIterable {
    case codex
    case opencode
    case grok

    /// All product-supported sources in display order.
    public static var allSupported: [UsageSource] { allCases }

    public var displayName: String {
        switch self {
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .grok: "Grok"
        }
    }

    public var shortLabel: String {
        switch self {
        case .codex: "C"
        case .opencode: "O"
        case .grok: "G"
        }
    }
}
