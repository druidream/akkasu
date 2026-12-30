# Akkasu known limits

## Accounting

- Unknown is not zero.
- Cursor cache is Unknown. Cache Hit Ratio is hidden unless cached input is reported.
- Mixed provider totals are a mixed ledger.
- Cursor `usageData.costInCents` is a cost field, not tokens.
- Cursor `promptTokenBreakdown.estimatedTokens` is an estimate of current context, not historical usage.

## Coverage

- Antigravity Desktop is readable when present. Missing IDE and CLI roots are Unavailable.
- Antigravity sessions with model-only generations remain incomplete. Provider coverage stays partial while those sessions exist.
- The 40 incomplete Antigravity sessions are generations with a model enum and no token fields. They are not zero-token sessions.
- Cursor ingestion uses nonzero bubble `tokenCount` after `usageUuid` dedup. Zero token bubbles are ignored.
- Many Cursor bubbles have no timestamp. Those records fall back to composer `lastUpdatedAt` and stay partial.
- Codex coverage is partial when some rollouts have no usage records, compressed files cannot be read, or the last thread cumulative total does not match the sum of incremental usage.
- `threads.tokens_used` does not fully match rollout totals and is not used as the ledger source.
- Grok Build is Unavailable until plaintext numeric usage records appear. Session blobs, transcripts, and the host store were probed. No numeric usage object was found. Akkasu does not decrypt blobs or estimate tokens.
- Claude Code and Gemini CLI are discovered when their directories exist. They are not ingested in this release, and they are not labeled Unavailable unless the directories are missing.
- All-time and Today totals include ingested sources only.

## Reconciliation

No official local billing export was found. Official figures must be entered manually.

## Runtime

- The app is unsandboxed so it can read the local tool stores.
- Cursor's state database is large. A WAL-safe scan copies it before reading.
- Akkasu does not estimate GPU, energy, or unverified cost.
