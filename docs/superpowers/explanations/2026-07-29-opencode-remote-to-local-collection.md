# OpenCode：从远端服务器采集数据库变为本地采集

**日期：** 2026-07-29  
**目的：** 将 OpenCode 原本依赖远端服务器（如 msg 主机）采集数据库的方式，切换到完全本地采集（通过复制数据库文件到本地 ~/.local/share/opencode/）。

## 背景与变化前

- 早期版本的 OpenCode 可能依赖远端服务器进行数据采集（通过 SSH 连接远程主机 root@msg:36.137.101.210，使用密钥 ~/.ssh/id_msg 拉取 opencode.db）。
- 这导致了跨平台或本地依赖问题，尤其是 macOS 环境中的 CodexIsland App。
- 采集方式是手动或脚本化的：通过 SSH 拉取数据库文件，然后复制到本地。

> **2026-07-29 纠正：** 下述 `.new*` 自动迁移方案会把新主库与旧 WAL/SHM 混用，
> 已从 Codex Island 删除。本文保留为事故背景，不再是当前操作说明。

## 历史采集步骤（已停用）

1. **远程主机准备**：
   - 远程主机 `msg` (36.137.101.210) 上存在 OpenCode 数据库：`/root/.local/share/opencode/opencode.db`（以及 .shm 和 .wal 文件，用于 WAL 模式）。

2. **本地复制**：
   - 使用 SSH 复制数据库文件到本地：
     ```
     scp -i ~/.ssh/id_msg root@msg:/root/.local/share/opencode/opencode.db* /Users/dongwenyu/.local/share/opencode/
     ```
   - 或通过工具复制为 .db.new 后缀的文件，避免覆盖主数据库。

3. **迁移到主数据库**（已移除）：
   - 旧实现曾由 `OpenCodePaths.discover()` 自动替换 `opencode.db` 和 sidecar。
   - 该流程不是 SQLite 一致性快照，并会在目标 WAL/SHM 已存在时中途失败。
   - 当前 Codex Island 不再迁移、复制或删除任何 OpenCode 数据库文件。

4. **数据库验证**：
   - 使用 `sqlite3` 检查：
     ```
     sqlite3 /Users/dongwenyu/.local/share/opencode/opencode.db "SELECT COUNT(*) FROM session_message;"
     ```
     确认表存在（如 session_message, session 等）。

## 代码变更

- **OpenCodePaths.swift**：
  - `migrateRemoteDBIfNeeded()` 已删除。
  - `discover()` 依次检查用户定义路径、标准本地路径，最后才回退到
    `opencode db path`。
  - 路径发现是只读操作，不修改 `.db`、WAL、SHM 或 `.new*`。

- **OpenCodeServerClient.swift**：
  - 此文件保留用于历史兼容或未来扩展（如果需要通过 HTTP 服务器代理采集），但当前未被 Collector 使用。
  - 主要采集逻辑已迁移到本地 SQLite + OpenCodePaths。

- **OpenCodeCollector.swift**：
  - 完全依赖本地路径和 SQLite 进行查询、增量收集、摘要构建等。
  - 无需远程 API 调用。

- **UsageCoordinator.swift** 等：
  - 设置切换通过 `setOpenCodeEnabled` 和数据库路径，全部本地化。

## 当前验证与清理

- **清理旧数据**：
  - 必须先停止使用目标库的 OpenCode 进程。
  - 将主库、WAL、SHM 与残留 `.new*` 一起移动到可恢复目录；禁止在线覆盖。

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

## 当前状态

- OpenCode 数据源为本地 SQLite 只读采集。
- Codex Island 不提供远端 DB 导入或自动迁移。
- 需要远端数据时，应由独立离线工具生成一致性快照，不能接入应用启动路径。

**参考**：
- OpenCodePaths.swift (迁移逻辑)
- OpenCodeCollector.swift (采集实现)
- 采集计划：docs/superpowers/plans/2026-07-29-opencode-remote-data-collection.md
