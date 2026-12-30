import Foundation

public struct ScanReport: Sendable {
    public var recordsUpserted: Int
    public var ledgerCount: Int
    public var diagnostics: [SourceDiagnostic]
    public var snapshot: ObservatorySnapshot
}

public enum ScanService {
    public static func scan(
        store: LedgerStore,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        timezone: TimeZone = .current
    ) throws -> ScanReport {
        let gemini = home.appendingPathComponent(".gemini")
        let cursorDB = CursorAdapter.defaultStateDB(home: home)
        let grok = GrokBuildAdapter.defaultRoot(home: home)

        let antigravity = AntigravityAdapter.scan(geminiHome: gemini, timezone: timezone)
        let cursor = CursorAdapter.scan(stateDB: cursorDB, timezone: timezone)
        let grokResult = GrokBuildAdapter.scan(root: grok)
        let codex = CodexAdapter.scan(codexHome: CodexAdapter.defaultHome(home: home), timezone: timezone)
        let others = DiagnosticsOnly.scan(home: home)

        let records = antigravity.records + cursor.records + grokResult.records + codex.records
        try store.upsert(records: records)
        let diagnostics = antigravity.diagnostics + cursor.diagnostics + grokResult.diagnostics + codex.diagnostics + others
        try store.replaceDiagnostics(diagnostics)

        let snapshot = Aggregation.snapshot(
            records: try store.records(),
            diagnostics: try store.diagnostics(),
            reconciliation: try store.reconciliationEntries(),
            timeZone: timezone
        )
        return ScanReport(
            recordsUpserted: records.count,
            ledgerCount: try store.recordCount(),
            diagnostics: diagnostics,
            snapshot: snapshot
        )
    }

    public static func load(store: LedgerStore, timezone: TimeZone = .current) throws -> ObservatorySnapshot {
        Aggregation.snapshot(
            records: try store.records(),
            diagnostics: try store.diagnostics(),
            reconciliation: try store.reconciliationEntries(),
            timeZone: timezone
        )
    }
}
