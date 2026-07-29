# OpenCode：从远端服务器采集数据库变为本地采集

**日期：** 2026-07-29  
**目的：** 将 OpenCode 原本依赖远端服务器（如 msg 主机）采集数据库的方式，切换到完全本地采集（通过复制数据库文件到本地 ~/.local/share/opencode/）。

## 背景与变化前

- 早期版本的 OpenCode 可能依赖远端服务器进行数据采集（通过 SSH 连接远程主机 root@msg:36.137.101.210，使用密钥 ~/.ssh/id_msg 拉取 opencode.db）。
- 这导致了跨平台或本地依赖问题，尤其是 macOS 环境中的 CodexIsland App。
- 采集方式是手动或脚本化的：通过 SSH 拉取数据库文件，然后复制到本地。

## 采集步骤（已完成）

1. **远程主机准备**：
   - 远程主机 `msg` (36.137.101.210) 上存在 OpenCode 数据库：`/root/.local/share/opencode/opencode.db`（以及 .shm 和 .wal 文件，用于 WAL 模式）。

2. **本地复制**：
   - 使用 SSH 复制数据库文件到本地：
     ```
     scp -i ~/.ssh/id_msg root@msg:/root/.local/share/opencode/opencode.db* /Users/dongwenyu/.local/share/opencode/
     ```
   - 或通过工具复制为 .db.new 后缀的文件，避免覆盖主数据库。

3. **迁移到主数据库**（已在 OpenCodePaths.swift 中实现）：
   - OpenCodePaths.discover() 会自动调用 `migrateRemoteDBIfNeeded()`：
     - 检查是否存在 `~/.local/share/opencode/opencode.db.new*`
     - 复制到 `opencode.db`（和 .shm/.wal）
     - 删除 .new* 文件
     - 打印成功日志

4. **数据库验证**：
   - 使用 `sqlite3` 检查：
     ```
     sqlite3 /Users/dongwenyu/.local/share/opencode/opencode.db "SELECT COUNT(*) FROM session_message;"
     ```
     确认表存在（如 session_message, session 等）。

## 代码变更

- **OpenCodePaths.swift**：
  - 添加了 `migrateRemoteDBIfNeeded()` 方法，处理 .db.new 迁移。
  - `discover()` 方法优先检查用户定义路径、CLI `opencode db path`（可选），然后默认路径。
  - 远端服务器采集的 SSH 逻辑已从主路径移除，改为本地发现。

- **OpenCodeServerClient.swift**：
  - 此文件保留用于历史兼容或未来扩展（如果需要通过 HTTP 服务器代理采集），但当前未被 Collector 使用。
  - 主要采集逻辑已迁移到本地 SQLite + OpenCodePaths。

- **OpenCodeCollector.swift**：
  - 完全依赖本地路径和 SQLite 进行查询、增量收集、摘要构建等。
  - 无需远程 API 调用。

- **UsageCoordinator.swift** 等：
  - 设置切换通过 `setOpenCodeEnabled` 和数据库路径，全部本地化。

## 后续验证与清理

- **清理旧数据**：
  - 移除旧的本地大数据库（3.7GB），或归档。
  - 删除 .new 文件以节省空间。

- **App 内验证**：
  - 打开 Codex Island Settings → OpenCode
  - 启用切换，点击“检测数据库路径”
  - 检查 UsageChartView、DataSourceHealthView 是否显示 OpenCode 数据
  - 确认 pet island 显示 OpenCode 来源

- **测试命令**：
  ```bash
  swift run CodexIslandSmoke
  ```
  - 运行 OpenCode 相关 smoke 测试（pagination, quota 等）。

## 优势

- **本地化**：完全脱离开源远端服务器依赖，提高跨平台稳定性（macOS / Windows / Linux）。
- **隐私与安全**：数据本地存储，无需持续远端连接。
- **性能**：SQLite 本地查询更快，无网络延迟。
- **易维护**：OpenCode 版本切换通过数据库 schema 自动适配（.v1 / .v2 / summaryOnly）。

## 状态

- 采集已完成，切换已生效。
- 建议：更新 AGENTS.md 和 usage dashboard 文档，确认数据源为本地 OpenCode。
- 如果需要保留远程 SSH 采集作为 fallback，可在 future improvement 中实现（见计划文件）。

**参考**：
- OpenCodePaths.swift (迁移逻辑)
- OpenCodeCollector.swift (采集实现)
- 采集计划：docs/superpowers/plans/2026-07-29-opencode-remote-data-collection.md
