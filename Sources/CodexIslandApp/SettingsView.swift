import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general = "常规"
    case opencode = "OpenCode"
    case grok = "Grok"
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
            case .grok:
                grokSettings
            case .display:
                displaySettings
            }
        }
        .frame(width: 480, height: 340)
    }

    private var generalSettings: some View {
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
    }

    private var grokSettings: some View {
        Form {
            Toggle("启用 Grok", isOn: $store.grokEnabled)
            Text("读取 ~/.grok 凭证、网关用量与 active_sessions。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Save & Refresh") {
                store.applySettings()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    private var displaySettings: some View {
        Form {
            Text("显示设置")
                .font(.headline)
            Text("更多显示选项将在后续版本添加。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
    }
}
