# Codex Usage — Agent Notes

## Mandatory post-change workflow

After **any** code change in this repo, agents MUST finish with both steps below (do not leave uncommitted or undeployed work):

1. **Commit** — stage relevant files and create a git commit (Chinese message, concise). Do **not** push unless the user explicitly asks.
2. **Local deploy** — package and replace the running app:

```bash
./scripts/deploy-local.sh
```

This builds a release `.app`, installs to `/Applications/CodexUsage.app`, and restarts Codex Usage.

### Quick checklist

- [ ] `swift build` / smoke tests green when the change touches collectors or UI
- [ ] `git add` + `git commit` (no secrets: `.env`, `auth.json`, API keys)
- [ ] `./scripts/deploy-local.sh`
- [ ] Confirm the usage panel shows the expected sources (Codex / OpenCode)

## Local deploy details

| Step | Command / path |
|------|----------------|
| Package only | `./scripts/package-app.sh` → `dist/CodexUsage.app` |
| Deploy + restart | `./scripts/deploy-local.sh` |
| Install target | `/Applications/CodexUsage.app` |
| Smoke | `swift run CodexUsageSmoke` |

## Data sources

- **Codex** — CodexBar history + `~/.codex` sessions
- **OpenCode** — local SQLite (toggle in Settings)
