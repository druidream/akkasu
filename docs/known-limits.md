# Akkasu known limits

## Accounting

- Unknown is not zero.
- Cursor cache is Unknown. Cache Hit Ratio is hidden unless cached input is reported.
- Mixed provider totals are a mixed ledger.
- Cursor `usageData.costInCents` is a cost field, not tokens.
- Cursor `promptTokenBreakdown.estimatedTokens` is an estimate of current context, not historical usage.

## Coverage

- Antigravity Desktop is readable when present. Missing IDE and CLI roots are Unavailable.
- Antigravity sessions with model-only generations remain incomplete.
- Cursor ingestion uses nonzero bubble `tokenCount` after `usageUuid` dedup. Zero token bubbles are ignored.
- Many Cursor bubbles have no timestamp. Those records fall back to composer `lastUpdatedAt` and stay partial.
- Grok Build is Unavailable until plaintext numeric usage records appear.
- Codex, Claude Code, and Gemini CLI are diagnostics only in this MVP.

## Reconciliation

No official local billing export was found. Official figures must be entered manually.

## Runtime

- The app is unsandboxed so it can read the local tool stores.
- Cursor's state database is large. A WAL-safe scan copies it before reading.
- Akkasu does not estimate GPU, energy, or unverified cost.
