# OpenCode SQLite 隔离与损坏恢复设计

## 目标

Codex Island 只能读取 OpenCode 的本地 SQLite，不得替换、迁移或删除正在使用的
`opencode.db`、WAL、SHM。标准本地路径存在时不得启动额外 OpenCode CLI。数据库已损坏时，
采集器应停止继续查询并返回数据源不可用，而不是形成持续日志和 I/O 风暴。

## 根因

`OpenCodePaths.migrateRemoteDBIfNeeded()` 在发现 `opencode.db.new` 后先删除主 DB，再复制
远端快照。目标 WAL/SHM 已存在时，`copyItem` 抛出 `file exists` 并中止清理，留下
“新主库 + 旧 WAL/SHM”。残留 `.new*` 又让每次应用启动重复执行该流程。OpenCode 随后对
不一致数据库返回 `disk I/O error`、`SQLITE_CORRUPT`，表现为执行中断、启动变慢和终端白屏。

## 设计

1. 删除 Codex Island 中全部 `.new*` 自动迁移逻辑。远端导入已经退出产品路径，不保留兼容
   分支。
2. 路径发现顺序固定为：用户指定路径、标准本地路径、OpenCode CLI 回退。标准路径存在时
   不创建任何子进程。
3. 为路径发现注入 home 目录和 CLI resolver，使 Smoke 能在临时目录验证：发现过程不修改
   主库、WAL、SHM 或 `.new*`，且不会调用 CLI。
4. `OpenCodeSQLite` 在 schema 探测失败，或查询返回 `SQLITE_CORRUPT`、`SQLITE_NOTADB`、
   `SQLITE_IOERR` 时关闭连接并标记不可用。`OpenCodeCollector` 同步该状态，返回
   `source_unavailable`。
5. 运行数据恢复时先温和终止只占用损坏共享库的交互式 OpenCode，把 `opencode.db*` 整体
   移到带时间戳的恢复目录，再由 OpenCode 创建新库。`auth.json`、隔离执行库和 ERP worktree
   均不移动。

## 性能与错误语义

正常启动不再承担 `opencode db path` 最多三秒的子进程等待。损坏库首次触发终止错误后，
后续轮询只返回数据源不可用，不重复执行 SQLite 查询。健康 WAL 数据库仍以只读连接采集。

## 验证

- Smoke 临时目录测试路径优先级、零文件修改、零 CLI 调用和损坏库拒绝。
- `swift build` 与 `swift run CodexIslandSmoke` 全绿。
- 新共享库 `PRAGMA quick_check` 返回 `ok`。
- 隔离执行库保持 `ok`，运行中的 OpenCode 续作 PID 不被终止。
- 打包部署后确认 Codex、OpenCode、Grok 三个来源仍显示。
