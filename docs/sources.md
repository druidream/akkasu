# Akkasu source inventory

This inventory lists the local paths Akkasu inspects. Access is read-only. Akkasu does not write to these stores.

## MVP sources

### Antigravity Desktop

- Root: `~/.gemini/antigravity`
- Conversations: `~/.gemini/antigravity/conversations/*.db`
- Optional sidecars: `*.db-wal`, `*.db-shm`

### Antigravity IDE and CLI

- `~/.gemini/antigravity-ide`
- `~/.gemini/antigravity-cli`
- Missing roots are reported as Unavailable, not zero.

### Cursor

- State DB: `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`
- Tables: `composerHeaders`, `cursorDiskKV`
- Keys: `composerData:<composerId>`, `bubbleId:<composerId>:<bubbleId>`

### Grok Build

- Sessions: `~/.grok/agent-host-daemon/sessions/<sessionId>/session.sqlite`
- Session metadata: `meta.json`
- Transcripts: `~/.grok/agent-host-daemon/projects/*/agent-transcripts/*.jsonl`
- Usage fields stay Unavailable unless a plaintext numeric usage record is found.

## Diagnostics-only sources

### Codex

- `~/.codex/sessions/**/*.jsonl`
- `~/.codex/sessions/**/*.jsonl.zst`
- `~/.codex/state_5.sqlite` table `threads.tokens_used`

### Claude Code

- `~/.claude/stats-cache.json`
- `~/.claude/projects/**/*.jsonl`

### Gemini CLI

- `~/.gemini/tmp/**/chats/*.jsonl`

## Akkasu store

Akkasu writes only to:

- `~/Library/Application Support/Akkasu/ledger.sqlite`

That store contains usage ledger rows, source diagnostics, and manual reconciliation entries. It does not contain prompts, responses, or source code.

## Why these reads are required

Akkasu needs read access to `~/.gemini`, `~/Library/Application Support/Cursor`, and `~/.grok` because those directories hold the local usage records. The MVP is an unsandboxed local app. Sandbox bookmarks would block these paths unless the user granted each one.

## Read-only rules

- Open SQLite with `mode=ro`
- Use `immutable=1` when the WAL is empty
- If the WAL has frames, copy the DB and WAL to a temporary directory and read the copy
- Do not open Keychain or credential files
- Do not send telemetry
