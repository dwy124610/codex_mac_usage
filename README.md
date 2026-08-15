# Codex Usage

> macOS 顶部悬浮用量面板——实时显示 Codex / OpenCode / Grok 的配额用量、Token 消耗、费用与运行中任务。

[English](README.en.md)

<p align="center">
  <img src="docs/screenshots/compact.png" width="480" alt="默认视图" />
</p>

## 特性

- **顶部悬浮面板**：吸附在屏幕顶部，默认紧凑、悬停展开，不遮挡工作区。
- **多数据源统一视图**：Codex、OpenCode、Grok 一键切换开关，用量自动合并。
- **配额实时监控**：5 小时 / 每周窗口用量百分比 + 重置倒计时（Codex、OpenCode）。
- **Token 与费用**：24 小时 Token 总量、估算费用（USD），以及输入 / 输出 / 缓存读取 / 缓存写入 / 推理 Token 明细，缓存命中率一目了然。
- **模型级拆分**：按 sol / luna / terra / other 展示各模型的用量与占比。
- **用量趋势图**：最近 1 小时 / 24 小时的分桶趋势。
- **运行中任务**：从本地会话实时追踪正在运行的 Codex / OpenCode 任务。
- **朱米宠物**：随采集状态变化（闲置 / 等待 / 工作中 / 专注）的桌面小宠物，贴图可自定义。
- **全局快捷键 ⌘D**：呼出面板到最前；再按一次回到桌面层（平时驻留在最底层，仅在显示桌面时可见）。
- **开机自启动**：首次启动自动注册（可在设置中关闭）。
- **健康采集**：单一采集器失败时自动保留上次成功数据，不影响其余指标。

## 支持的来源

| 来源 | 说明 | 数据位置 |
|------|------|----------|
| Codex | 配额、Token、费用、运行任务 | `~/.codex/sessions`（JSONL 会话文件） |
| OpenCode | 配额、Token、费用（默认关闭，可在设置中开启） | 本地 SQLite（自动检测路径） |
| Grok | Token、费用 | Grok Gateway 计费 API |

所有数据均在本机读取，运行时不依赖网络（宠物图片内置）。

## 界面

- **默认（紧凑）**：周用量百分比、重置倒计时、朱米宠物、24h Token / 费用。
- **展开（悬停）**：指标卡片（今日 / 最近 1 小时 / 24 小时）、模型拆分、趋势图、运行中任务列表。
- **菜单栏**：Refresh / Expand Panel / Bring to Front (⌘D) / Settings… / Quit。

## 数据指标说明

### 配额（用量百分比）

| 指标 | 含义 | 数据来源 |
|------|------|----------|
| 周配额 | 本周（周一起）已用额度百分比 | Codex：官方会话里的 `rate_limits`（周窗口 10080 分钟）；OpenCode：本周 `opencode-go` 花费 ÷ 每周 $30 限额 |
| 5 小时配额 | 滚动 5 小时窗口已用额度百分比 | Codex：会话 `rate_limits`（5 小时窗口 300 分钟）；OpenCode：近 5 小时花费 ÷ $12 限额 |
| 重置倒计时 | 距配额重置还剩多久 | Codex：服务端返回的 `resets_at`；OpenCode：窗口起点 + 窗口长度 |

> 说明：配额百分比由官方服务端（Codex）或本地花费估算（OpenCode）给出，数值可能略滞后于实时用量。

### Token 与费用

| 指标 | 含义 |
|------|------|
| 输入 Token | 每次请求新发送的 prompt token（未命中缓存的部分） |
| 缓存读取 | 命中上下文缓存的 token，通常费用较低 |
| 缓存写入 | 写入缓存的 token |
| 输出 Token | 模型生成的回复 token |
| 推理 Token | 模型内部思考（reasoning）产生的 token |
| 缓存命中率 | 缓存读取 ÷ 全部输入，越高表示重复上下文利用越好、越省钱 |
| 费用 (USD) | 按各来源计价规则估算；部分数据缺失时以 `*` 标注（如 `$1.23*`） |
| 今日 / 近 1h / 近 24h | 对应时间段的 Token 总量与费用 |

### 模型拆分（仅 Codex）

| 模型 | 含义 |
|------|------|
| sol / luna / terra | Codex 官方模型系列（自动识别别名，如 gpt-5.6-sol） |
| other | 未识别或自定义模型 |

每行展示该模型的输入 / 输出 / 命中率，以及占 Codex 用量的比例。

### 运行中任务

通过检测本地会话文件最近是否有写入来判断任务是否在运行（5 分钟内无写入视为空闲）。Codex 任务名取自会话索引，OpenCode 取自最近的 assistant 消息。

## 朱米宠物

桌面右下角的小宠物，随采集状态变化：

| 状态 | 显示 | 含义 |
|------|------|------|
| `zhumi-idle` | 闲置 | 一切正常，暂无运行任务 |
| `zhumi-working` | 工作中 | 检测到运行中的任务 |
| `zhumi-waiting` | 等待 | 首次启动正在建立 Token 索引（校准），稍候片刻 |
| `zhumi-attention` | 专注/告警 | 所有数据源均不可用，或数据出现问题，需要检查 |

### 自定义贴图

贴图为 PNG 格式，按状态命名存放在 app 内 `Contents/Resources/zhumi/` 目录：

```
zhumi-idle.png       闲置
zhumi-working.png    工作中
zhumi-waiting.png    等待
zhumi-attention.png  告警
```

**替换方法（源码构建）**：将同名图片放入 `Sources/CodexUsageApp/Resources/zhumi/`，重新执行 `./scripts/package-app.sh` 打包即可。建议尺寸约 96×96pt 以内，透明背景效果最佳。

## 配置说明

点击菜单栏图标 → **Settings…**（快捷键 ⌘,），共三个标签页：

### 常规

| 配置项 | 默认值 | 说明 |
|--------|--------|------|
| 开机自启动 | 开 | 登录时自动启动（SMAppService） |
| CODEX_HOME | `~/.codex` | Codex 会话目录 |
| Poll interval (sec) | 10 | 采集轮询间隔，5–60 秒可调 |

修改后点击 **Save & Refresh** 生效。

### OpenCode

| 配置项 | 说明 |
|--------|------|
| 数据库路径 | 留空则自动检测（等价于 `opencode db path`），也可点击「检测数据库路径」 |

### 显示

- Codex / OpenCode / Grok 三个开关，关闭后立即停止采集并从面板隐藏；面板高度随行数自动调整。
- 全部关闭时，面板只显示宠物状态。

## 环境要求

- macOS 14+
- Swift 6（构建）
- sqlite3（`brew install sqlite3`）

## 构建与运行

```bash
# 打包为 .app（输出到 dist/CodexUsage.app）
./scripts/package-app.sh

# 打开
open dist/CodexUsage.app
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
swift run CodexUsageSmoke
```

## 截图

<p align="center">
  <img src="docs/screenshots/expanded.png" width="640" alt="展开视图" />
</p>

<p align="center">
  <img src="docs/screenshots/settings.png" width="480" alt="设置面板" />
</p>

## 常见问题

### 数据是从哪里来的？需要安装其他软件吗？

所有数据都来自本机，**不需要安装任何额外软件**（CodexBar 等均已移除依赖）：

- **Codex**：直接读取 `~/.codex/sessions/` 下的会话文件（Codex 官方 CLI/桌面版都会写入）。
- **OpenCode**：读取本机 opencode 的 SQLite 数据库（`opencode db path` 可查询路径）。
- **Grok**：Grok Gateway 计费 API（需先在设置中开启并配置凭据）。

### 为什么我的配额显示 0%？

配额数据来自官方服务端返回的 `rate_limits`，如果显示 0% 且你确认有使用：

1. 可能是在使用新的模型（如 Spark），它有独立配额且当前确实未消耗——面板显示的是主账号（Codex）的配额。
2. 服务端可能暂时没有推送最新数据，稍等下一次轮询（默认 10 秒）会自动更新。

### 为什么我的用量 / 费用显示 0 或 "—"？

- 首次启动需要建立 Token 索引（扫描历史会话），此时宠物会显示「等待」状态，完成后自动恢复。
- 费用显示带 `*`（如 `$0.5*`）表示部分请求缺少费用信息，为估算值。
- 某个来源未开启（OpenCode / Grok 默认关闭），在 Settings → 显示 中开启。

### 数据多久刷新一次？

默认每 10 秒轮询一次，可在 Settings → 常规 → Poll interval 调整（5–60 秒）。面板顶部的时间戳也会每秒更新。

### 为什么任务列表和实际不符？

运行任务是通过检测会话文件「最近是否有写入」推断的（5 分钟内无写入视为结束），长任务中间有停顿可能会短暂误判；任务名取自会话索引，未命名会话会显示为目录名或 ID 前 8 位。

### 隐私安全吗？

安全。所有数据只在你的电脑上读取和计算，应用本身不联网（Grok 数据源除外，它需要请求 Grok Gateway 计费接口）。

### 怎么退出 / 停止？

- 菜单栏图标 → **Quit**。
- 或命令行：`./scripts/start.sh stop`。

### 开机自启动怎么关闭？

菜单栏图标 → **Settings…** → 常规 → 关闭「开机自启动」。

### 快捷键是什么？

`⌘D`（Command + D）呼出面板到最前；再次按下回到桌面层（启动后面板驻留在桌面层，仅显示桌面时可见）。菜单栏也可点击 Bring to Front 或 Refresh 手动操作。

### 可以自定义宠物贴图吗？

可以，见上方「朱米宠物 → 自定义贴图」一节，替换同名 PNG 后重新打包即可。

### 迁移 / 数据存储在哪里？

Token 索引缓存在 `~/Library/Application Support/CodexUsage/token-index-v2.json`（可删除，应用会自动重建，首次重建稍慢）。设置存储在系统偏好（UserDefaults）中。

## License

[Apache License 2.0](LICENSE)
