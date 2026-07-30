import SwiftUI
import CodexIslandCore

struct OpenCodeSettingsView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        Form {
            if !store.openCodeEnabled {
                Text("OpenCode 已在「显示」中关闭。开启后可配置数据库路径。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("数据库路径", text: $store.openCodeDBPath)
                .disabled(!store.openCodeEnabled)

            Text("数据库路径将自动检测。留空则使用 `opencode db path` 的结果。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("检测数据库路径") {
                if let url = OpenCodePaths.discover() {
                    store.openCodeDBPath = url.path
                }
            }
            .disabled(!store.openCodeEnabled)

            Button("Save & Refresh") {
                store.applySettings()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!store.openCodeEnabled)
        }
        .padding(20)
    }
}
