# OpenCode SQLite 隔离与损坏恢复 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 阻止 Codex Island 改写 OpenCode 状态库，消除正常路径的 CLI 启动，并让损坏库快速熔断。

**Architecture:** `OpenCodePaths` 只负责无副作用的路径选择；`OpenCodeSQLite` 负责识别终止性
SQLite 错误并关闭连接；`OpenCodeCollector` 把连接失效映射为现有
`source_unavailable` 健康状态。真实数据恢复与代码修复分离执行。

**Tech Stack:** Swift 6、Foundation、SQLite C API、CodexIslandSmoke

## Global Constraints

- 不接手或修改 `/Users/dongwenyu/yt-erp` 的 ERP 业务代码。
- 不推送远端。
- 代码修改后必须中文提交并运行 `./scripts/deploy-local.sh`。
- 任何共享数据库移动前先确认精确占用进程，并保留可恢复备份。

---

### Task 1: 无副作用路径发现

**Files:**
- Modify: `Sources/CodexIslandCore/OpenCode/OpenCodePaths.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Consumes: 本地 OpenCode home 目录和可选用户路径。
- Produces: `OpenCodePaths.discover(userDefined:homeDirectory:cliResolver:) -> URL?`

- [ ] **Step 1: 写失败测试**

在 `runOpenCodePathTests()` 中创建临时 home、`opencode.db`、WAL、SHM 与 `.new*`，保存每个
文件的原始 bytes；调用带注入参数的 `discover`，断言返回标准路径、CLI 调用次数为零、所有
bytes 不变。删除标准 DB 后再断言 CLI 回退被调用。

- [ ] **Step 2: 验证 RED**

运行 `rtk proxy swift build`，预期因新 `discover` 参数尚不存在而编译失败。

- [ ] **Step 3: 实现最小修复**

删除 `migrateRemoteDBIfNeeded()`；实现以下顺序：

```swift
public static func discover(
    userDefined path: String? = nil,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    cliResolver: (() -> URL?)? = nil
) -> URL? {
    if let path, !path.isEmpty {
        let url = URL(fileURLWithPath: path)
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }
    if let local = defaultPath(homeDirectory: homeDirectory) {
        return local
    }
    return (cliResolver ?? detectViaCLI)()
}
```

- [ ] **Step 4: 验证 GREEN**

运行 `rtk proxy swift run CodexIslandSmoke`，预期路径 fixture 通过且不再出现远端迁移日志。

### Task 2: 损坏数据库熔断

**Files:**
- Modify: `Sources/CodexIslandCore/OpenCode/OpenCodeSQLite.swift`
- Modify: `Sources/CodexIslandCore/OpenCode/OpenCodeCollector.swift`
- Test: `Sources/CodexIslandSmoke/main.swift`

**Interfaces:**
- Consumes: SQLite prepare/step 返回码。
- Produces: 终止错误后 `OpenCodeSQLite.db == nil`，采集健康状态为 `source_unavailable`。

- [ ] **Step 1: 写失败测试**

创建内容为普通文本的 `corrupt.db`，断言
`OpenCodeCollector.openDatabase(userDefinedPath:) == false`，随后 snapshot 的 tokens health
为 `.error/.sourceUnavailable`。

- [ ] **Step 2: 验证 RED**

运行 `rtk proxy swift run CodexIslandSmoke`，预期损坏库打开断言失败。

- [ ] **Step 3: 实现最小修复**

`OpenCodeSQLite.open` 在 schema 为 `.unsupported` 时关闭连接并返回 false；
`queryRows` 保存 prepare/step 返回码，在 finalize 后对
`SQLITE_CORRUPT/SQLITE_NOTADB/SQLITE_IOERR` 调用 `close()`。Collector 在 rebuild 或增量
查询后同步 `sqlite.schema`，连接关闭时返回 `source_unavailable`。

- [ ] **Step 4: 验证 GREEN**

运行 `rtk proxy swift run CodexIslandSmoke`，预期损坏库 fixture 和既有 fixture 全部通过。

### Task 3: 恢复、验证、提交与部署

**Files:**
- Modify: `docs/superpowers/explanations/2026-07-29-opencode-remote-to-local-collection.md`
- Runtime data: `~/.local/share/opencode/opencode.db*`

**Interfaces:**
- Consumes: 已损坏共享 DB bundle。
- Produces: 可恢复归档、健康新库、已部署 `/Applications/CodexIsland.app`。

- [ ] **Step 1: 文档纠正**

把旧说明中的自动迁移标记为已移除，并记录 Codex Island 只读本地采集约束。

- [ ] **Step 2: 完整验证代码**

运行 `rtk proxy swift build`、`rtk proxy swift run CodexIslandSmoke` 与
`rtk git diff --check`，预期全部退出 0。

- [ ] **Step 3: 恢复共享库**

确认 PID 46822 只占用隔离库；向白屏交互进程发送 SIGINT。创建时间戳恢复目录，将共享目录
中的 `opencode.db*` 全部移动进去；运行 `opencode session list` 生成新库并以
`PRAGMA quick_check` 验证 `ok`。

- [ ] **Step 4: 中文原子提交**

暂存 Core、Smoke 和文档文件，创建提交：

```text
修复：隔离 OpenCode 状态库读取
```

- [ ] **Step 5: 本地部署与真实验证**

运行 `rtk proxy ./scripts/deploy-local.sh` 和 `rtk proxy swift run CodexIslandSmoke`，确认
应用重启、共享库仍为 `ok`，Codex/OpenCode/Grok 来源可见。
