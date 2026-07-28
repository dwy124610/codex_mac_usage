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

## Next Steps for Plan
- Update `OpenCodePaths.swift` to optionally support remote SSH fetch if CLI not present (future improvement).
- Test with `swift run CodexIslandSmoke` to confirm no breakage.
- Update usage dashboard plan (2026-07-28-usage-dashboard-redesign.md) to reference this remote data source.

## Verification
- Run: `sqlite3 /Users/dongwenyu/.local/share/opencode/opencode.db "SELECT COUNT(*) FROM session_message;"` after switch.
- Confirm data appears in UsageChartView, DataSourceHealthView, and pet island.

**Status:** Data collected and ready for display in /plan and app UI.