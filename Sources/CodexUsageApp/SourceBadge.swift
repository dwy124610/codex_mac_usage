import SwiftUI
import CodexUsageCore

struct SourceBadge: View {
    let source: UsageSource

    var body: some View {
        Text(source.shortLabel)
            .font(.system(size: 10, weight: .black, design: .rounded))
            .foregroundStyle(foreground)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    private var foreground: Color {
        switch source {
        case .codex: UsageTheme.goldBright
        case .opencode: UsageTheme.openCode
        case .grok: UsageTheme.grok
        }
    }

    private var background: Color {
        switch source {
        case .codex: UsageTheme.gold.opacity(0.25)
        case .opencode: UsageTheme.openCode.opacity(0.25)
        case .grok: UsageTheme.grok.opacity(0.25)
        }
    }
}

/// Compact model chip for Codex overview rows (sol / luna / terra).
struct ModelBadge: View {
    let modelKey: String
    var source: UsageSource = .codex

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .black, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var label: String {
        let key = modelKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return "?" }
        if key.count <= 5 { return key }
        return String(key.prefix(5))
    }

    private var color: Color {
        switch modelKey.lowercased() {
        case "sol":
            return UsageTheme.goldBright
        case "luna":
            return UsageTheme.violet
        case "terra":
            return UsageTheme.healthy
        default:
            switch source {
            case .codex: return UsageTheme.goldSoft
            case .opencode: return UsageTheme.openCode
            case .grok: return UsageTheme.grok
            }
        }
    }
}
