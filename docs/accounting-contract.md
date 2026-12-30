# Akkasu usage accounting contract

Parser version family: `akkasu-1`

This contract defines how Akkasu stores, includes, aggregates, and reconciles local token usage. Token usage is not compute, energy, or cost.

## UsageRecord

Each ledger row stores:

| Field | Meaning |
| --- | --- |
| `id` | Stable record id used for upsert |
| `provider` | Vendor or product family, for example `google`, `cursor`, `xai` |
| `tool` | Local tool, for example `antigravity`, `cursor`, `grok-build` |
| `sessionId` | Local conversation or composer id |
| `requestId` | Generation, message, or usage uuid |
| `parentId` | Optional parent session or composer |
| `subagentId` | Optional subagent id |
| `timestamp` | Event time, if known |
| `timezone` | Timezone used for day and month buckets |
| `model` | Model label, or `unknown` |
| `input` | Input tokens |
| `cachedInput` | Cache-read / cached input tokens |
| `cacheWrite` | Cache-write tokens |
| `output` | Output tokens |
| `reasoning` | Reasoning / thoughts tokens |
| `reportedTotal` | Total reported by the source, if any |
| `tokenKind` | `reported`, `derived`, `estimated`, or `unknown` for each token field |
| `provenance` | Source path, record type, parser version |
| `coverage` | `complete`, `partial`, or `unavailable` |

Token fields are optional integers. A missing field is stored as unknown, not as `0`.

## TokenValue kinds

- `reported`: the source stored this integer.
- `derived`: Akkasu computed the value from reported fields using a documented inclusion rule.
- `estimated`: the source stored an estimate, such as Cursor `promptTokenBreakdown.estimatedTokens`. Estimates are not ledger usage.
- `unknown`: the source did not provide the field.

Display uses Unknown or Unavailable. It does not substitute `0`.

## Unknown versus zero

- Unknown is not zero.
- A reported `0` is zero only when the source actually stored `0`, or when proto3 omitted a field that the schema treats as a zero default **and** at least one sibling token field is present.
- Antigravity proto3 omission: if a usage message has any token counter, omitted `input`, `output`, `cache_read`, or `cache_write` are reported zeros.
- Antigravity usage with no token counters is unknown / incomplete.
- Cursor `tokenCount` of `{inputTokens: 0, outputTokens: 0}` on tool or sibling bubbles is not a usage record.
- Cursor cache, cache write, and reasoning are Unknown. Cache Hit Ratio is hidden unless cached input is reported.
- Grok Build with no plaintext usage record is Unavailable.
- Codex `cache_write_input_tokens` of `0` is a reported zero when the field is present.

## Inclusion rules

### Do not double-count included fields

- Do not add reasoning to output when the provider already includes reasoning in output.
- Do not add cached input to input when the provider already includes cache in input.
- Do not add cache write to input unless the source documents that inclusion.

### Derived totals

Antigravity:

- Input excludes cache read.
- Derived total = input + cached input + output.
- Cache hit ratio = cached input / (input + cached input), only when cached input is reported.

Cursor:

- Input and output are reported per generation.
- Cache is Unknown.
- Derived total = input + output, labeled partial because cache is unknown.
- Cache hit ratio is hidden.

Codex:

- `token_usage_record.payload.usage` is incremental per `response_id`.
- `turn_token_usage` is cumulative within a turn. Do not sum it.
- `thread_token_usage` is cumulative within a thread. Do not sum it.
- `total_tokens` = input + output.
- Cached input is included in input. Do not add it again.
- Reasoning is included in output. Do not add it again.
- Cache hit ratio = cached input / input, only when both fields are reported.
- Subagent and guardian threads keep their own usage records. Child rows store `parentId` and `subagentId`.
- `threads.tokens_used` is a local counter, not the ledger source.

Gemini CLI, diagnostics only:

- `total` = input + output + thoughts.
- Thoughts are not added again to output.

### Incremental versus cumulative

- Incremental records may be summed.
- Cumulative records may be used as a latest snapshot, never summed across turns.
- Cursor bubble `tokenCount` is treated as incremental per generation after `usageUuid` dedup.
- Antigravity `ModelUsageStats` is treated as incremental per generation after `message_id` dedup.

## Dedup and rescan

Stable ids:

- Antigravity: `antigravity:<sessionId>:<messageId|responseId|fallback>`
- Cursor: `cursor:<composerId>:<usageUuid>` when the usage group has one token pair
- Cursor fallback: `cursor:<composerId>:<bubbleId>` when `usageUuid` is missing or the group contains conflicting token pairs
- Codex: `codex:<threadId>:<responseId>`
- Grok Build: no usage rows while Unavailable

Rescans upsert by stable id. Totals never grow just because the app scanned again.

Akkasu persists only ledger rows, diagnostics, and manual reconciliation entries. It does not persist prompts, responses, or source code.

## Time buckets

- Store the event timestamp when the source provides one.
- Bucket by the local timezone recorded on the scan, unless the user later chooses another zone.
- Day key: `YYYY-MM-DD`
- Month key: `YYYY-MM`
- Records with no timestamp stay in all-time totals and are counted as undated. They are omitted from daily and monthly series.
- Cursor fallback timestamp from composer `lastUpdatedAt` is allowed and marks the record `partial`.

## Coverage

| Coverage | Meaning |
| --- | --- |
| `complete` | Required token fields for that source are present |
| `partial` | Some usage is readable, but fields, timestamps, models, or sessions are missing |
| `unavailable` | The source exists or is expected, but usage cannot be read |

Source diagnostics use a separate status:

| Status | Meaning |
| --- | --- |
| `complete` | The source was ingested and no incomplete sessions remain |
| `partial` | The source was ingested, but some sessions or fields are missing |
| `discovered` | The store is present and readable, and this release does not ingest it |
| `unavailable` | The store is missing, or usage cannot be read |

A source with Unavailable coverage contributes no zero totals.

Provider coverage follows source completeness. Ingested Antigravity rows can be complete while the Antigravity provider stays partial because some sessions have generations with no token fields.

Known subtotals stay visible when some fields are unknown. The slice is marked partial.

All-time and Today coverage describe ingested sources only. They stay partial when another discovered, incomplete, or unreadable source is present. Uncovered tools are not counted as zero.

Cross-provider totals are labeled as a mixed ledger. They are not a comparable compute or cost figure.

## Aggregation

All-time, monthly, and daily views sum included ledger rows.

Peak day is the local day with the highest derived total among dated rows.

Provider and model breakdowns keep Unknown model as its own bucket.

Display default is M/B with exact values available.

## Reconciliation

Official server usage and billing files were not found locally. Reconciliation uses manual entry:

- provider
- period start / end
- official input, cached input, output, total, or cost, as provided by the user
- note

Delta = official figure − Akkasu figure for the same provider and period, when both sides are present.

Akkasu does not invent official numbers. Cursor `costInCents` is not official billing.

## Privacy

- Offline
- Read-only access to other tools
- No Keychain
- No credential files
- No telemetry
- Unsandboxed local app is acceptable for MVP if sandbox bookmarks would block `~/.gemini`, `~/Library/Application Support/Cursor`, and `~/.grok`
