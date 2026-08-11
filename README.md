# Codex Island

> macOS 上的「灵动岛」——实时显示 Codex / OpenCode / Grok 的配额用量、Token 消耗、费用与运行中任务。

[English](README.en.md)

<p align="center">
  <img src="docs/screenshots/compact.png" width="480" alt="默认视图" />
</p>

## 特性

- **仿灵动岛的悬浮面板**：吸附在屏幕顶部，默认紧凑、悬停展开，不遮挡工作区。
- **多数据源统一视图**：Codex、OpenCode、Grok 一键切换开关，用量自动合并。
- **配额实时监控**：5 小时 / 每周窗口用量百分比 + 重置倒计时（Codex）。
- **Token 与费用**：24 小时 Token 总量、估算费用（USD），以及输入 / 输出 / 缓存读取 / 缓存写入 / 推理 Token 明细，缓存命中率一目了然。
- **模型级拆分**：按 sol / luna / terra / other 展示各模型的用量与占比。
- **用量趋势图**：最近 1 小时 / 24 小时的分桶趋势。
- **运行中任务**：从本地会话实时追踪正在运行的 Codex 任务。
- **朱米宠物**：随采集状态变化（闲置 / 等待 / 工作中 / 专注）的桌面小宠物。
- **全局快捷键 ⌃D**：随时显示 / 隐藏灵动岛。
- **开机自启动**：首次启动自动注册（可在设置中关闭）。
- **健康采集**：单一采集器失败时自动保留上次成功数据，不影响其余指标。

## 支持的来源

| 来源 | 说明 | 数据位置 |
|------|------|----------|
| Codex | 配额、Token、费用、运行任务 | CodexBar history + `~/.codex` sessions |
| OpenCode | Token、费用（默认关闭，可在设置中开启） | 本地 SQLite（自动检测路径） |
| Grok | Token、费用 | Grok Gateway 计费 API |

所有数据均在本机读取，运行时不依赖网络（宠物图片内置）。

## 界面

- **默认（紧凑）**：周用量百分比、重置倒计时、朱米宠物、24h Token / 费用。
- **展开（悬停）**：指标卡片（今日 / 最近 1 小时 / 24 小时）、模型拆分、趋势图、运行中任务列表。
- **菜单栏**：Refresh / Expand Island / Show-Hide Island (⌃D) / Settings… / Quit。

## 配置说明

点击菜单栏图标 → **Settings…**（快捷键 ⌘,），共三个标签页：

### 常规

| 配置项 | 默认值 | 说明 |
|--------|--------|------|
| 开机自启动 | 开 | 登录时自动启动（SMAppService） |
| CodexBar history | `~/Library/Application Support/CodexBar/` | CodexBar 历史记录目录 |
| CODEX_HOME | `~/.codex` | Codex 会话目录 |
| CodexBarCLI | `~/bin/codexbar-cli` | CodexBar 命令行工具 |
| Poll interval (sec) | 30 | 采集轮询间隔，5–60 秒可调 |

修改后点击 **Save & Refresh** 生效。

### OpenCode

| 配置项 | 说明 |
|--------|------|
| 数据库路径 | 留空则自动检测（等价于 `opencode db path`），也可点击「检测数据库路径」 |

### 显示

- Codex / OpenCode / Grok 三个开关，关闭后立即停止采集并从灵动岛隐藏；面板高度随行数自动调整。
- 全部关闭时，灵动岛只显示宠物状态。

## 环境要求

- macOS 14+
- Swift 6（构建）
- sqlite3（`brew install sqlite3`）
- CodexBar（Codex 来源需要）

## 构建与运行

```bash
# 打包为 .app（输出到 dist/CodexIsland.app）
./scripts/package-app.sh

# 打开
open dist/CodexIsland.app
```

### 生命周期管理

```bash
./scripts/start.sh start     # 启动
./scripts/start.sh stop      # 停止
./scripts/start.sh restart   # 重启
```

### 本地部署（开发用）

```bash
./scripts/deploy-local.sh    # 构建 + 安装到 /Applications + 重启
```

### 验证

```bash
swift run CodexIslandSmoke
```

## 截图

<p align="center">
  <img src="docs/screenshots/expanded.png" width="640" alt="展开视图" />
</p>

<p align="center">
  <img src="docs/screenshots/settings.png" width="480" alt="设置面板" />
</p>

## License

待定（开源前补充）。
