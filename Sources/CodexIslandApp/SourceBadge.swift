import SwiftUI
import CodexIslandCore

struct SourceBadge: View {
    let source: UsageSource

    var body: some View {
        Text(source.shortLabel)
            .font(.system(size: 8, weight: .black, design: .rounded))
            .foregroundStyle(foreground)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(background, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    private var foreground: Color {
        switch source {
        case .codex: IslandTheme.goldBright
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }

    private var background: Color {
        switch source {
        case .codex: IslandTheme.gold.opacity(0.25)
        case .opencode: IslandTheme.openCode.opacity(0.25)
        case .grok: IslandTheme.grok.opacity(0.25)
        }
    }
}
