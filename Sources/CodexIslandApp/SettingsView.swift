import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: IslandStore

    var body: some View {
        Form {
            Toggle("开机自启动", isOn: $store.launchAtLoginEnabled)
            Text("全局快捷键：⌥D 显示 / 隐藏灵动岛")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("CodexBar history", text: $store.historyPath)
            TextField("CODEX_HOME", text: $store.codexHomePath)
            TextField("CodexBarCLI", text: $store.cliPath)
            HStack {
                Text("Poll interval (sec)")
                Slider(value: $store.pollIntervalSeconds, in: 5 ... 60, step: 1)
                Text("\(Int(store.pollIntervalSeconds))")
                    .monospacedDigit()
                    .frame(width: 28, alignment: .trailing)
            }
            Button("Save & Refresh") {
                store.applySettings()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
        .frame(width: 480)
    }
}
