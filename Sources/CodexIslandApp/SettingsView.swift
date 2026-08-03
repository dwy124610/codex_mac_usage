import SwiftUI
import CodexIslandCore

enum SettingsTab: String, CaseIterable {
    case general = "常规"
    case opencode = "OpenCode"
    case display = "显示"

    var label: String { rawValue }
}

struct SettingsView: View {
    @ObservedObject var store: IslandStore
    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    Text(tab.label).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.top, 12)

            switch selectedTab {
            case .general:
                generalSettings
            case .opencode:
                OpenCodeSettingsView(store: store)
            case .display:
                displaySettings
            }
        }
        .frame(width: 480, height: 340)
    }

    private var generalSettings: some View {
        Form {
            Toggle("开机自启动", isOn: $store.launchAtLoginEnabled)
            Text("全局快捷键：⌃D 显示 / 隐藏灵动岛")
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
    }

    private var displaySettings: some View {
        Form {
            Text("展示来源")
                .font(.headline)

            Toggle("Codex", isOn: $store.codexEnabled)
                .onChange(of: store.codexEnabled) { _, _ in
                    store.applySourceVisibility()
                }
            Toggle("OpenCode", isOn: $store.openCodeEnabled)
                .onChange(of: store.openCodeEnabled) { _, _ in
                    store.applySourceVisibility()
                }
            Toggle("Grok", isOn: $store.grokEnabled)
                .onChange(of: store.grokEnabled) { _, _ in
                    store.applySourceVisibility()
                }

            Text("关闭后立即停止采集并从灵动岛隐藏；面板高度会随行数调整。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if store.enabledSources.isEmpty {
                Text("当前未启用任何数据源，灵动岛将只显示宠物状态。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(20)
    }
}
