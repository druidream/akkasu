# Akkasu discovery report

This report records local file formats and accounting rules used by Akkasu. Access is read-only. Prompts, responses, source files, session identifiers, and live usage totals are not copied into this repository.

Akkasu is a personal usage ledger. Token counts are not compute, energy, or cost. Local logs can be incomplete. Provider fields are not interchangeable.

## Scope

Discovery inventoried Codex, Antigravity, Grok Build, Cursor, Claude Code, and Gemini CLI.

Ingestion covers Antigravity, Cursor, and Codex. Grok Build stays Unavailable unless a later scan finds plaintext numeric usage. Claude Code and Gemini CLI appear as discovered sources when their files are present. They are not ingested as zero.

## Inventory

| Tool | Primary local store | MVP |
| --- | --- | --- |
| Antigravity Desktop | `~/.gemini/antigravity/conversations/*.db` | ingest |
| Antigravity IDE | `~/.gemini/antigravity-ide` | diagnostics |
| Antigravity CLI | `~/.gemini/antigravity-cli` | diagnostics |
| Cursor | `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` | ingest |
| Grok Build | `~/.grok/agent-host-daemon/sessions/*/session.sqlite` | diagnostics / Unavailable unless plaintext usage appears |
| Codex | `~/.codex/sessions`, `~/.codex/archived_sessions`, `~/.codex/state_5.sqlite` | ingest |
| Claude Code | `~/.claude/stats-cache.json`, project jsonl | diagnostics only |
| Gemini CLI | `~/.gemini/tmp/**/chats/*.jsonl` | diagnostics only |

No official server usage or billing export was found in these local stores. Reconciliation is manual entry of official figures.

Missing roots are reported as Unavailable, not zero.

## Antigravity Desktop

Path: `~/.gemini/antigravity/conversations/*.db`

`ModelUsageStats` fields observed from the local language-server descriptor and conversation protobuf:

| Field | Number | Meaning |
| --- | --- | --- |
| model | 1 | model enum |
| input | 2 | input tokens, excludes cache read |
| output | 3 | output tokens |
| cache write | 4 | present in the schema; may be absent in scanned records |
| cache read | 5 | cached input tokens |
| message_id | 7 | stable generation id |
| response_id | 11 | fallback id |

Accounting rules:

- Input excludes cache read.
- Total = input + cache read + output.
- Proto3 omits zero values. A missing cache-read field is not missing usage.
- Dedup by `message_id`.
- Planner steps (`step_type` 15) and checkpoint steps (`step_type` 23) can both carry usage.
- `gen_metadata` duplicates planner usage; it is a fallback, not a second count.
- When a checkpoint primary usage record exists, it wins over retries. Retry-only checkpoints still count.
- Some generations have a model enum and no token fields. Those sessions are incomplete, not zero.

SQLite WAL readers can update `-shm` even with `mode=ro`. Akkasu opens empty-WAL databases with `immutable=1`. If the WAL has frames, Akkasu copies the database and WAL into a temporary directory and reads the copy.

## Cursor

Path: `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`

Relevant tables and keys:

- `composerHeaders`
- `composerData:*`
- `bubbleId:*`, including `/s:` stream chunks that Akkasu skips

Bubble semantics:

- `tokenCount` is per assistant generation, not a thread cumulative total. Input values rise and fall inside a composer. Last input does not reliably equal `composerData.contextTokensUsed`.
- Nonzero bubbles carry `usageUuid`. Stream and tool sibling bubbles usually store `0/0` and share the uuid.
- Akkasu dedups by `usageUuid`.
- When a usage group contains nearby but different token pairs, those stay as separate records keyed by bubble id, with a diagnostic.
- Nonzero bubbles with no `usageUuid` are keyed by bubble id.
- On some composers, `composerData.usageData.*.amount` matches the unique usage-group count. `costInCents` is a cost field, not tokens. Akkasu does not convert cost to tokens and does not treat it as official billing.
- `promptTokenBreakdown.categories[].estimatedTokens` is an estimate of current context composition. It is not historical usage.
- Model name is often missing on bubbles. Composer `modelConfig.modelName` may be used as a derived fallback.
- Many nonzero bubbles have no `createdAt`. Time buckets then fall back to composer `lastUpdatedAt` and the record is marked partial.
- Observed token keys on bubbles: `inputTokens`, `outputTokens`. Cache, cache write, and reasoning fields may be absent.

Cursor coverage is partial:

- Cache is Unknown, not zero. Cache Hit Ratio stays hidden.
- Most composers may have no nonzero token bubbles.
- Missing timestamps and model names reduce bucket and model completeness.

## Grok Build

Path: `~/.grok/agent-host-daemon/sessions/*/session.sqlite`

Observed session layout:

- Session directories with `session.sqlite` and `meta.json`
- Optional WAL/SHM files
- Session tables: `ItemTable`, `cursorDiskKV`
- Transcript jsonl files under `~/.grok/agent-host-daemon/projects/*/agent-transcripts`

If a scan finds no plaintext usage record with numeric token fields, the adapter reports Unavailable. It does not guess a total from encrypted or non-usage blobs. Source-code text that merely mentions token field names is not treated as usage.

Later probes also checked length-prefixed blobs, transcripts, `data.sqlite` key names, and `daemon.log`. Transcript `turn_ended` rows store `type` and `status` only. Usage-like transcript strings were tool commands or source text. Encryption key values were not read.

## Codex

- Plain rollouts: `*.jsonl`
- Compressed rollouts: `*.jsonl.zst`
- Archived rollouts: `~/.codex/archived_sessions`
- `token_usage_record` is wrapped as `{timestamp, ordinal, type, payload}`
- `payload.usage` is incremental per `response_id`
- `turn_token_usage` is cumulative within a turn
- `thread_token_usage` is cumulative across the thread
- `total_tokens` = input + output. Cached input is included in input. Reasoning is included in output.
- `threads.tokens_used` does not match the sum of rollout usage records
- `threads.rollout_path` stores a `.jsonl` path even when only `.jsonl.zst` exists
- Subagent and guardian threads store their own usage
- See `docs/expansion-01.md` for the live verification counts

## Claude Code, diagnostics only

- Project jsonl files may contain Anthropic-style usage fields.
- `stats-cache.json` may contain `modelUsage`, `dailyModelTokens`, and `totalSessions`. Empty local stats stay diagnostics only.

## Gemini CLI, diagnostics only

Leftover chats under `~/.gemini/tmp/**/chats/*.jsonl` may contain `tokens.{input,output,cached,thoughts,tool,total}`:

- `total` = input + output + thoughts

## Implications for Akkasu

1. Unknown is not zero. Missing Cursor cache stays Unknown.
2. Cross-provider totals are a mixed ledger, not a comparable compute or cost figure.
3. Antigravity can be ingested with reported token fields and cache hit ratio.
4. Cursor can be ingested as partial input/output usage after `usageUuid` dedup.
5. Grok Build stays Unavailable until a plaintext usage record is found.
6. Codex is ingested from incremental `token_usage_record.payload.usage` rows, including compressed and archived rollouts.
7. Claude Code and Gemini CLI stay discovered and not ingested.
8. Official reconciliation requires manual entry.
9. Provider coverage follows source completeness. All-time and Today totals include ingested sources only.
