# Opencode Data Remote Collection Plan

> **Superseded 2026-07-29:** 此计划中的 `.new*` 自动迁移已确认会破坏在线 SQLite
> 主库/WAL/SHM 一致性，现已移除。当前事实源是本地 OpenCode 数据库的只读采集。

**Date:** 2026-07-29  
**Goal:** Collect the opencode database from the remote host `msg` (36.137.101.210) using SSH key `~/.ssh/id_msg` (root user) and integrate it into the local Codex Island app so that `OpenCodeCollector` and usage dashboard can display the data.

## SSH Configuration Used
- Host: `msg`
- HostName: 36.137.101.210
- User: root
- IdentityFile: ~/.ssh/id_msg
- IdentitiesOnly: yes

## Collection Steps (Already Performed)
1. Connected via SSH and verified opencode DB files exist at `/root/.local/share/opencode/opencode.db` (and .shm, .wal for WAL mode).
2. Copied the database files to local home:
   - `/Users/dongwenyu/.local/share/opencode/opencode.db.new`
   - `/Users/dongwenyu/.local/share/opencode/opencode.db-shm.new`
   - `/Users/dongwenyu/.local/share/opencode/opencode.db-wal.new`
3. The new DB contains tables including `session_message`, `message`, `session`, `workspace`, `project`, etc. (schema supports v1/v2 levels).
4. Historical activation steps（禁止再次执行）:
   - Copy new DB to main location: `cp /Users/dongwenyu/.local/share/opencode/opencode.db.new /Users/dongwenyu/.local/share/opencode/opencode.db`
   - Handle WAL if needed: `cp ...-shm.new ...-shm && cp ...-wal.new ...-wal`
   - 不得再用 `OpenCodePaths.discover()` 导入；它现在只做无副作用路径发现。

## Integration with Codex Island
- `OpenCodePaths.discover()` 只选择本地路径，不再替换任何数据库文件。
- The huge old local DB (3.7GB) can be archived or removed after switch to avoid bloat.
- Verify in app: Settings toggle OpenCode data source, usage charts should now show data from remote.

## 完成说明
- 采集已完成（SSH 复制数据库文件）。
- 自动迁移已移除；应用只读打开 OpenCode 自己维护的本地 SQLite。
- 完整解释文档：`docs/superpowers/explanations/2026-07-29-opencode-remote-to-local-collection.md`

**Next Steps**（已完成，无需更新代码）：
- 清理旧大数据库（可选）。
- 测试：`swift run CodexIslandSmoke` 中的 OpenCode 测试。
- 确认 App 中 OpenCode 数据源显示正确（Settings toggle + UsageChartView）。

## Verification
- Run: `sqlite3 /Users/dongwenyu/.local/share/opencode/opencode.db "SELECT COUNT(*) FROM session_message;"` 
- Confirm data appears in UsageChartView, DataSourceHealthView, and pet island.

**Status:** 已完成切换，从远端服务器采集变为本地采集。
