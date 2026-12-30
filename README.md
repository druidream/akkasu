# Akkasu

Akkasu is a local-first macOS usage ledger for AI tools. It reads local records, stores a traceable ledger, and shows what is known, partial, or unavailable.

Token usage is not compute, energy, or cost. Cross-provider totals are a mixed ledger.

## What this release does

- Discovers Codex, Antigravity, Grok Build, Cursor, Claude Code, and Gemini CLI from local files
- Ingests Antigravity, Cursor, and Codex usage into `~/Library/Application Support/Akkasu/ledger.sqlite`
- Marks Grok Build Unavailable unless a later scan finds plaintext numeric usage records
- Marks Claude Code and Gemini CLI as discovered when their files are present and not ingested
- Shows menu bar and main window views for all-time, today, monthly, daily, provider, model, composition, peak day, coverage, reconciliation, and diagnostics
- Displays M/B by default, with exact values
- Treats Unknown as Unknown, not zero

## Build and run

Requirements: macOS 14+, Xcode 16+ or the Swift 6 toolchain.

```bash
cd akkasu
swift test
xcodebuild -project Akkasu.xcodeproj -scheme Akkasu -configuration Debug -destination 'platform=macOS' build
open ~/Library/Developer/Xcode/DerivedData/Akkasu-*/Build/Products/Debug/Akkasu.app
```

A release app bundle can also be built with:

```bash
./Scripts/build-app.sh
open .build/Akkasu.app
```

Headless scan:

```bash
swift run akkasu-scan
```

The first scan copies Cursor's live `state.vscdb` when a WAL is present. That database is large. Later scans upsert by stable record id and do not inflate totals.

## Data sources

Akkasu reads these paths read-only:

- `~/.gemini/antigravity`
- `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`
- `~/.codex/sessions`
- `~/.codex/archived_sessions`
- `~/.codex/state_5.sqlite`
- `~/.grok`

Diagnostics also inspect:

- `~/.claude`
- `~/.gemini/tmp`

See `docs/discovery.md`, `docs/expansion-01.md`, `docs/sources.md`, and `docs/accounting-contract.md`.

## Privacy

- Offline
- Read-only access to other tools
- No Keychain
- No credential files
- No telemetry
- Akkasu stores ledger rows, diagnostics, and manual reconciliation entries only
- Prompts, responses, and source code are not persisted

The app is unsandboxed. Sandbox bookmarks would block `~/.gemini`, `~/Library/Application Support/Cursor`, `~/.grok`, and `~/.codex` unless each path was granted.

SQLite sources are opened with `mode=ro`. Empty WAL files use `immutable=1`. If a WAL has frames, Akkasu copies the database and WAL to a temporary directory and reads the copy so the original files stay unchanged.

Akkasu depends on undocumented local log formats from third-party tools. If those formats change, affected sources may become partial or Unavailable. Akkasu does not guess missing totals.

## Known limits

- Antigravity IDE and CLI directories may be missing. They show as Unavailable.
- Antigravity sessions with generations that have no token fields are incomplete, not zero.
- Cursor cache, cache write, and reasoning are not present on bubbles. Cache Hit Ratio stays hidden for Cursor and for the mixed ledger.
- Cursor coverage is partial. Many composers have only zero `tokenCount` tool or sibling bubbles.
- Cursor model names are often missing. Unknown model is kept as its own bucket.
- Cursor `costInCents` is not converted to tokens and is not treated as official billing.
- Grok Build session blobs and transcripts may have no plaintext usage records. Grok Build is Unavailable in that case.
- Codex coverage stays partial when some rollouts have no usage records or when `thread_token_usage` does not match the sum of incremental `usage`.
- Codex `threads.tokens_used` does not match rollout usage totals and is not the ledger source.
- Claude Code and Gemini CLI are discovered when present and are not ingested in this release.
- All-time and Today totals include ingested sources only. Uncovered tools are not counted as zero.
- Official server usage and billing files were not found locally. Reconciliation uses manual entry.
- Mixed Antigravity, Cursor, and Codex totals add different provider semantics. They are not a comparable compute or cost figure.
- Third-party tools may change local log formats without notice. Akkasu then reports partial or Unavailable coverage for the affected source.

## License

MIT. See `LICENSE`.
