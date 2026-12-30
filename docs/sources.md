# Akkasu source inventory

This inventory lists the local paths Akkasu inspects. Access is read-only. Akkasu does not write to these stores.

## Ingested sources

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

### Codex

- Active rollouts: `~/.codex/sessions/**/*.jsonl`
- Compressed historical rollouts: `~/.codex/sessions/**/*.jsonl.zst`
- Archived rollouts: `~/.codex/archived_sessions/*`
- Thread metadata: `~/.codex/state_5.sqlite` tables `threads` and `thread_spawn_edges`
- Akkasu reads `id`, `model`, `thread_source`, and parent ids. It does not persist titles, previews, or first user messages.
- Compressed files are decompressed to memory with the local `zstd` CLI. Source files are not rewritten.

### Grok Build

- Sessions: `~/.grok/agent-host-daemon/sessions/<sessionId>/session.sqlite`
- Session metadata: `meta.json`
- Transcripts: `~/.grok/agent-host-daemon/projects/*/agent-transcripts/*.jsonl`
- Host store: `~/.grok/agent-host-daemon/data.sqlite`
- Usage fields stay Unavailable unless a plaintext numeric usage record is found.
- Encryption key values are not read.

## Diagnostics-only sources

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

Akkasu needs read access to `~/.gemini`, `~/Library/Application Support/Cursor`, `~/.grok`, and `~/.codex` because those directories hold the local usage records. The app is unsandboxed. Sandbox bookmarks would block these paths unless the user granted each one.

## Read-only rules

- Open SQLite with `mode=ro`
- Use `immutable=1` when the WAL is empty
- If the WAL has frames, copy the DB and WAL to a temporary directory and read the copy
- Do not open Keychain or credential files
- Do not send telemetry
