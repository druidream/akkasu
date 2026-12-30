# Source Expansion 01

Date: 2026-12-30
Method: read-only, offline inspection of local stores. Credentials, encryption key values, prompts, and responses were not copied.

## Codex

Readable usage lives in rollout JSONL:

- Active plain files: `~/.codex/sessions/**/*.jsonl` — 136 files
- Compressed historical files: `~/.codex/sessions/**/*.jsonl.zst` — 329 files
- Archived compressed files: `~/.codex/archived_sessions/*.jsonl.zst` — 8 files

Plain and zst thread sets did not overlap. `threads.rollout_path` stores a `.jsonl` path. 315 of those paths were missing as plain files and present as `.jsonl.zst`.

`token_usage_record` is wrapped as `{timestamp, ordinal, type, payload}`. Payload fields used by Akkasu: `thread_id`, `session_id`, `turn_id`, `response_id`, `model`, `usage`, `turn_token_usage`, `thread_token_usage`.

Verified semantics:

- `usage` is incremental per `response_id`
- `turn_token_usage` is cumulative within a turn
- `thread_token_usage` is cumulative within a thread
- `total_tokens` = `input_tokens` + `output_tokens`
- `cached_input_tokens` ≤ `input_tokens`
- `reasoning_output_tokens` ≤ `output_tokens`
- `event_msg.token_count.info.last_token_usage` matched the latest `token_usage_record.usage` in every file that had both
- `response_id` values were unique in the scanned files

Do not sum `turn_token_usage` or `thread_token_usage`. Sum `usage`.

Live incremental totals from this scan:

| Store | Files with usage | Records | Input | Cached | Output | Reasoning | Total |
| --- | --- | --- | --- | --- | --- | --- | --- |
| plain | 125 / 136 | 4,727 | 504,739,003 | 489,695,906 | 2,191,428 | 220,184 | 506,930,431 |
| zst | 298 / 329 | 25,238 | 4,408,888,280 | 4,310,877,208 | 12,288,641 | 3,582,748 | 4,421,176,921 |
| archived | 7 / 8 | 380 | 59,951,988 | 58,194,304 | 293,463 | 84,471 | 60,245,451 |

`state_5.sqlite.threads.tokens_used` summed to 4,964,013,217. Last readable `thread_token_usage.total_tokens` summed to 4,995,049,756. 372 threads matched, 37 differed, 42 had no readable usage record. `tokens_used` is a local thread counter, not the ledger source.

Subagent usage is stored on the child thread. 35 spawn-edge children and 167 of 200 `guardian_review` threads had readable usage. Child usage is ingested as its own records with `parentId` / `subagentId`.

No official server usage export was found. `logs_2.sqlite` contained the string `input_tokens` without numeric usage objects.

## Grok Build

Further probes after the MVP:

- 581 session directories
- `~/.grok/agent-host-daemon/data.sqlite` holds exec config, requested model, subagent links, and `blobEncryptionKey` names. Key values were not read.
- Session blobs are mixed UTF-8 JSON, length-prefixed payloads, images, and undecodable binary. 385,501 blobs remained undecodable without using encryption keys.
- Length-prefixed and UTF-8 JSON contained no numeric usage objects
- 323 transcripts use `role` / `message` and `turn_ended` with `type` and `status` only
- Transcript hits for `input_tokens` were tool commands or source text, not usage records
- `daemon.log` contains the words token/usage and no `input_tokens` field

Grok Build usage remains Unavailable. Akkasu does not estimate tokens from text length or encrypted blobs.

## Live adapter verification

After ingestion on this Mac:

- Codex ledger rows matched an independent incremental recount of readable rollouts
- Rescan added only new live Codex rows; Antigravity and Cursor counts stayed stable
- Ledger rows contained no conversation text
- Antigravity provider coverage is partial because 40 of 107 sessions remain incomplete
- Claude Code and Gemini CLI report `discovered`
- Grok Build remains Unavailable

## Coverage defects in the MVP

- Antigravity Providers showed `complete` because ingested records had timestamps, while Diagnostics showed `partial` because 40 of 107 sessions had generations with no token fields
- Claude Code and Gemini CLI were labeled Unavailable even though their files are present and simply not ingested
- Today could show `complete` from dated ingested rows while other tools remained uncovered
- Mixed cached-input display hid Antigravity's known cache subtotal because Cursor cache is Unknown
