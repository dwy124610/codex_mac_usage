import SwiftUI
import CodexIslandCore

struct DataSourceHealthView: View {
    let sources: [UsageSource: SourceSnapshot]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(UsageSource.allCases.filter { sources[$0] != nil }, id: \.self) { source in
                HStack(spacing: 3) {
                    Circle()
                        .fill(color(for: source))
                        .frame(width: 5, height: 5)
                    Text(source.shortLabel)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(labelColor(for: source))
                }
            }
        }
    }

    private func color(for source: UsageSource) -> Color {
        guard let snap = sources[source] else { return IslandTheme.error }
        let allOk = snap.health.allSatisfy { $0.status == .ok }
        return allOk ? IslandTheme.healthy : IslandTheme.error
    }

    private func labelColor(for source: UsageSource) -> Color {
        switch source {
        case .codex: IslandTheme.goldSoft
        case .opencode: IslandTheme.openCode
        case .grok: IslandTheme.grok
        }
    }
}
