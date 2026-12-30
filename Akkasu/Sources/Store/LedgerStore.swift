import Foundation
import SQLite3

public final class LedgerStore: @unchecked Sendable {
    public let directory: URL
    public let databaseURL: URL
    private var db: OpaquePointer?

    public init(directory: URL? = nil) throws {
        let dir = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Akkasu", isDirectory: true)
        self.directory = dir
        self.databaseURL = dir.appendingPathComponent("ledger.sqlite")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try open()
        try migrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public func upsert(records: [UsageRecord]) throws {
        try exec("BEGIN")
        do {
            for record in records {
                try upsert(record)
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    public func replaceDiagnostics(_ diagnostics: [SourceDiagnostic]) throws {
        try exec("DELETE FROM diagnostics")
        for item in diagnostics {
            try run(
                """
                INSERT INTO diagnostics(id, tool, status, path, summary, evidence)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                bind: [item.id, item.tool, item.status.rawValue, item.path, item.summary, item.evidence]
            )
        }
    }

    public func saveReconciliation(_ entry: ReconciliationEntry) throws {
        try run(
            """
            INSERT OR REPLACE INTO reconciliation(
              id, provider, period_start, period_end, official_input, official_cached_input,
              official_output, official_total, official_cost, note
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            bind: [
                entry.id,
                entry.provider,
                entry.periodStart,
                entry.periodEnd,
                entry.officialInput.map(String.init) ?? "",
                entry.officialCachedInput.map(String.init) ?? "",
                entry.officialOutput.map(String.init) ?? "",
                entry.officialTotal.map(String.init) ?? "",
                entry.officialCost ?? "",
                entry.note
            ]
        )
    }

    public func records() throws -> [UsageRecord] {
        let rows = try query("SELECT * FROM usage_records")
        return rows.compactMap(Self.record(from:))
    }

    public func diagnostics() throws -> [SourceDiagnostic] {
        try query("SELECT * FROM diagnostics").compactMap { row in
            guard let id = row["id"]?.string,
                  let tool = row["tool"]?.string,
                  let statusRaw = row["status"]?.string,
                  let status = SourceStatus(rawValue: statusRaw),
                  let path = row["path"]?.string,
                  let summary = row["summary"]?.string,
                  let evidence = row["evidence"]?.string
            else { return nil }
            return SourceDiagnostic(id: id, tool: tool, status: status, path: path, summary: summary, evidence: evidence)
        }
    }

    public func reconciliationEntries() throws -> [ReconciliationEntry] {
        try query("SELECT * FROM reconciliation").compactMap { row in
            guard let id = row["id"]?.string,
                  let provider = row["provider"]?.string,
                  let start = row["period_start"]?.string,
                  let end = row["period_end"]?.string
            else { return nil }
            return ReconciliationEntry(
                id: id,
                provider: provider,
                periodStart: start,
                periodEnd: end,
                officialInput: emptyToNil(row["official_input"]?.string).flatMap(Int64.init),
                officialCachedInput: emptyToNil(row["official_cached_input"]?.string).flatMap(Int64.init),
                officialOutput: emptyToNil(row["official_output"]?.string).flatMap(Int64.init),
                officialTotal: emptyToNil(row["official_total"]?.string).flatMap(Int64.init),
                officialCost: emptyToNil(row["official_cost"]?.string),
                note: row["note"]?.string ?? ""
            )
        }
    }

    public func recordCount() throws -> Int {
        Int(try query("SELECT COUNT(*) AS n FROM usage_records").first?["n"]?.int64 ?? 0)
    }

    public func containsConversationText() throws -> Bool {
        let rows = try query("SELECT source_path, record_type, model, session_id, request_id FROM usage_records LIMIT 50")
        for row in rows {
            for key in ["source_path", "record_type", "model", "session_id", "request_id"] {
                if let value = row[key]?.string, value.count > 512 {
                    return true
                }
            }
        }
        return false
    }

    private func open() throws {
        if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
            throw SQLiteError.open("Unable to open Akkasu ledger at \(databaseURL.path)")
        }
    }

    private func migrate() throws {
        try exec(
            """
            CREATE TABLE IF NOT EXISTS usage_records (
              id TEXT PRIMARY KEY,
              provider TEXT NOT NULL,
              tool TEXT NOT NULL,
              session_id TEXT NOT NULL,
              request_id TEXT NOT NULL,
              parent_id TEXT,
              subagent_id TEXT,
              timestamp REAL,
              timezone TEXT NOT NULL,
              model TEXT NOT NULL,
              input_value INTEGER,
              input_kind TEXT NOT NULL,
              cached_input_value INTEGER,
              cached_input_kind TEXT NOT NULL,
              cache_write_value INTEGER,
              cache_write_kind TEXT NOT NULL,
              output_value INTEGER,
              output_kind TEXT NOT NULL,
              reasoning_value INTEGER,
              reasoning_kind TEXT NOT NULL,
              reported_total_value INTEGER,
              reported_total_kind TEXT NOT NULL,
              derived_total_value INTEGER,
              derived_total_kind TEXT NOT NULL,
              source_path TEXT NOT NULL,
              record_type TEXT NOT NULL,
              parser_version TEXT NOT NULL,
              coverage TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS diagnostics (
              id TEXT PRIMARY KEY,
              tool TEXT NOT NULL,
              status TEXT NOT NULL,
              path TEXT NOT NULL,
              summary TEXT NOT NULL,
              evidence TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS reconciliation (
              id TEXT PRIMARY KEY,
              provider TEXT NOT NULL,
              period_start TEXT NOT NULL,
              period_end TEXT NOT NULL,
              official_input TEXT,
              official_cached_input TEXT,
              official_output TEXT,
              official_total TEXT,
              official_cost TEXT,
              note TEXT
            );
            """
        )
    }

    private func upsert(_ record: UsageRecord) throws {
        try run(
            """
            INSERT INTO usage_records (
              id, provider, tool, session_id, request_id, parent_id, subagent_id, timestamp, timezone, model,
              input_value, input_kind, cached_input_value, cached_input_kind, cache_write_value, cache_write_kind,
              output_value, output_kind, reasoning_value, reasoning_kind, reported_total_value, reported_total_kind,
              derived_total_value, derived_total_kind, source_path, record_type, parser_version, coverage
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              provider=excluded.provider,
              tool=excluded.tool,
              session_id=excluded.session_id,
              request_id=excluded.request_id,
              parent_id=excluded.parent_id,
              subagent_id=excluded.subagent_id,
              timestamp=excluded.timestamp,
              timezone=excluded.timezone,
              model=excluded.model,
              input_value=excluded.input_value,
              input_kind=excluded.input_kind,
              cached_input_value=excluded.cached_input_value,
              cached_input_kind=excluded.cached_input_kind,
              cache_write_value=excluded.cache_write_value,
              cache_write_kind=excluded.cache_write_kind,
              output_value=excluded.output_value,
              output_kind=excluded.output_kind,
              reasoning_value=excluded.reasoning_value,
              reasoning_kind=excluded.reasoning_kind,
              reported_total_value=excluded.reported_total_value,
              reported_total_kind=excluded.reported_total_kind,
              derived_total_value=excluded.derived_total_value,
              derived_total_kind=excluded.derived_total_kind,
              source_path=excluded.source_path,
              record_type=excluded.record_type,
              parser_version=excluded.parser_version,
              coverage=excluded.coverage
            """,
            bind: [
                record.id,
                record.provider,
                record.tool,
                record.sessionId,
                record.requestId,
                record.parentId ?? "",
                record.subagentId ?? "",
                record.timestamp.map { String($0.timeIntervalSince1970) } ?? "",
                record.timezone,
                record.model,
                record.input.value.map(String.init) ?? "",
                record.input.kind.rawValue,
                record.cachedInput.value.map(String.init) ?? "",
                record.cachedInput.kind.rawValue,
                record.cacheWrite.value.map(String.init) ?? "",
                record.cacheWrite.kind.rawValue,
                record.output.value.map(String.init) ?? "",
                record.output.kind.rawValue,
                record.reasoning.value.map(String.init) ?? "",
                record.reasoning.kind.rawValue,
                record.reportedTotal.value.map(String.init) ?? "",
                record.reportedTotal.kind.rawValue,
                record.derivedTotal.value.map(String.init) ?? "",
                record.derivedTotal.kind.rawValue,
                record.sourcePath,
                record.recordType,
                record.parserVersion,
                record.coverage.rawValue
            ]
        )
    }

    private func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(error)
            throw SQLiteError.step(message)
        }
    }

    private func run(_ sql: String, bind: [String]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in bind.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        if sqlite3_step(statement) != SQLITE_DONE {
            throw SQLiteError.step(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func query(_ sql: String) throws -> [[String: SQLiteValue]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        var rows: [[String: SQLiteValue]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: SQLiteValue] = [:]
            for i in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, i))
                row[name] = SQLiteValue(statement: statement, index: i)
            }
            rows.append(row)
        }
        return rows
    }

    private static func record(from row: [String: SQLiteValue]) -> UsageRecord? {
        guard let id = row["id"]?.string,
              let provider = row["provider"]?.string,
              let tool = row["tool"]?.string,
              let sessionId = row["session_id"]?.string,
              let requestId = row["request_id"]?.string,
              let timezone = row["timezone"]?.string,
              let model = row["model"]?.string,
              let sourcePath = row["source_path"]?.string,
              let recordType = row["record_type"]?.string,
              let parserVersion = row["parser_version"]?.string,
              let coverageRaw = row["coverage"]?.string,
              let coverage = Coverage(rawValue: coverageRaw)
        else { return nil }
        let timestamp: Date? = {
            if let value = row["timestamp"]?.string, let interval = Double(value) {
                return Date(timeIntervalSince1970: interval)
            }
            if let value = row["timestamp"]?.int64 {
                return Date(timeIntervalSince1970: Double(value))
            }
            return nil
        }()
        return UsageRecord(
            id: id,
            provider: provider,
            tool: tool,
            sessionId: sessionId,
            requestId: requestId,
            parentId: emptyToNil(row["parent_id"]?.string),
            subagentId: emptyToNil(row["subagent_id"]?.string),
            timestamp: timestamp,
            timezone: timezone,
            model: model,
            input: field(row, "input"),
            cachedInput: field(row, "cached_input"),
            cacheWrite: field(row, "cache_write"),
            output: field(row, "output"),
            reasoning: field(row, "reasoning"),
            reportedTotal: field(row, "reported_total"),
            derivedTotal: field(row, "derived_total"),
            sourcePath: sourcePath,
            recordType: recordType,
            parserVersion: parserVersion,
            coverage: coverage
        )
    }

    private static func field(_ row: [String: SQLiteValue], _ prefix: String) -> TokenField {
        let kind = TokenKind(rawValue: row["\(prefix)_kind"]?.string ?? "unknown") ?? .unknown
        let value = emptyToNil(row["\(prefix)_value"]?.string).flatMap(Int64.init) ?? row["\(prefix)_value"]?.int64
        if kind == .unknown {
            return .unknown
        }
        return TokenField(value: value, kind: kind)
    }
}

private func emptyToNil(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
}
