# Opencode Data Remote Collection Plan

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
4. To activate:
   - Copy new DB to main location: `cp /Users/dongwenyu/.local/share/opencode/opencode.db.new /Users/dongwenyu/.local/share/opencode/opencode.db`
   - Handle WAL if needed: `cp ...-shm.new ...-shm && cp ...-wal.new ...-wal`
   - Or use `OpenCodePaths.discover()` which will pick up the .db file.

## Integration with Codex Island
- No code change needed — the existing `OpenCodePaths.discover()` and `OpenCodeCollector` will automatically use the local `opencode.db`.
- The huge old local DB (3.7GB) can be archived or removed after switch to avoid bloat.
- Verify in app: Settings toggle OpenCode data source, usage charts should now show data from remote.

## 完成说明
- 采集已完成（SSH 复制数据库文件）。
- 切换已生效：`OpenCodePaths.discover()` 自动迁移 `.db.new*` → `opencode.db`，并使用本地 SQLite 采集。
- 完整解释文档：`docs/superpowers/explanations/2026-07-29-opencode-remote-to-local-collection.md`

**Next Steps**（已完成，无需更新代码）：
- 清理旧大数据库（可选）。
- 测试：`swift run CodexIslandSmoke` 中的 OpenCode 测试。
- 确认 App 中 OpenCode 数据源显示正确（Settings toggle + UsageChartView）。

## Verification
- Run: `sqlite3 /Users/dongwenyu/.local/share/opencode/opencode.db "SELECT COUNT(*) FROM session_message;"` 
- Confirm data appears in UsageChartView, DataSourceHealthView, and pet island.

**Status:** 已完成切换，从远端服务器采集变为本地采集。