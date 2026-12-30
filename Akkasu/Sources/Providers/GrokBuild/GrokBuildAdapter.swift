import Foundation

public enum GrokBuildAdapter {
    public static let parserVersion = "akkasu-grok-1"

    public static func defaultRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".grok")
    }

    public static func scan(root: URL = defaultRoot()) -> AdapterResult {
        let sessions = root.appendingPathComponent("agent-host-daemon/sessions")
        guard FileManager.default.fileExists(atPath: sessions.path) else {
            return AdapterResult(
                records: [],
                diagnostics: [
                    SourceDiagnostic(
                        id: "grok-build",
                        tool: "grok-build",
                        status: .unavailable,
                        path: sessions.path,
                        summary: "Unavailable",
                        evidence: "Grok Build sessions directory missing"
                    )
                ]
            )
        }

        let sessionDirs = ((try? FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var plaintextHits = 0
        var encryptedOrBinary = 0
        var probed = 0
        var records: [UsageRecord] = []

        for session in sessionDirs {
            let db = session.appendingPathComponent("session.sqlite")
            guard FileManager.default.fileExists(atPath: db.path) else { continue }
            probed += 1
            guard let sqlite = try? ReadOnlySQLite(path: db) else { continue }
            for table in ["ItemTable", "cursorDiskKV"] {
                try? sqlite.forEach("SELECT key, value FROM \(table)") { row in
                    guard let data = row["value"]?.data else { return }
                    if let text = String(data: data, encoding: .utf8), let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                        let found = extractUsage(json)
                        if !found.isEmpty {
                            plaintextHits += found.count
                            // Plaintext usage objects that are source code or schema text are ignored.
                            for usage in found where usage.isNumericRecord {
                                records.append(
                                    makeRecord(
                                        sessionId: session.lastPathComponent,
                                        usage: usage,
                                        sourcePath: db.path
                                    )
                                )
                            }
                        }
                    } else if containsUsageNeedle(data) {
                        encryptedOrBinary += 1
                    }
                }
            }
        }

        if records.isEmpty {
            return AdapterResult(
                records: [],
                diagnostics: [
                    SourceDiagnostic(
                        id: "grok-build",
                        tool: "grok-build",
                        status: .unavailable,
                        path: sessions.path,
                        summary: "Unavailable",
                        evidence: "Probed \(probed) sessions. No plaintext numeric usage records. Binary/non-UTF8 blobs with usage-like bytes: \(encryptedOrBinary). Transcripts are not treated as usage. Totals are not guessed."
                    )
                ]
            )
        }

        return AdapterResult(
            records: records,
            diagnostics: [
                SourceDiagnostic(
                    id: "grok-build",
                    tool: "grok-build",
                    status: .partial,
                    path: sessions.path,
                    summary: "\(records.count) plaintext usage records",
                    evidence: "Plaintext hits: \(plaintextHits). Binary usage-like blobs ignored: \(encryptedOrBinary)."
                )
            ]
        )
    }

    private static func containsUsageNeedle(_ data: Data) -> Bool {
        let needles = ["\"input_tokens\"", "\"output_tokens\"", "\"tokenCount\"", "\"prompt_tokens\""]
        return needles.contains { needle in
            data.range(of: Data(needle.utf8)) != nil
        }
    }

    private static func extractUsage(_ object: Any) -> [GrokUsage] {
        var found: [GrokUsage] = []
        walk(object, into: &found)
        return found
    }

    private static func walk(_ object: Any, into found: inout [GrokUsage]) {
        if let dict = object as? [String: Any] {
            if let usage = GrokUsage(dict) {
                found.append(usage)
            }
            for value in dict.values {
                walk(value, into: &found)
            }
        } else if let array = object as? [Any] {
            for value in array {
                walk(value, into: &found)
            }
        }
    }

    private static func makeRecord(sessionId: String, usage: GrokUsage, sourcePath: String) -> UsageRecord {
        let input = usage.input.map(TokenField.reported) ?? .unknown
        let output = usage.output.map(TokenField.reported) ?? .unknown
        let cached = usage.cached.map(TokenField.reported) ?? .unknown
        return UsageRecord(
            id: "grok-build:\(sessionId):\(usage.id)",
            provider: "xai",
            tool: "grok-build",
            sessionId: sessionId,
            requestId: usage.id,
            timestamp: usage.timestamp,
            timezone: TimeZone.current.identifier,
            model: usage.model ?? "unknown",
            input: input,
            cachedInput: cached,
            cacheWrite: .unknown,
            output: output,
            reasoning: usage.reasoning.map(TokenField.reported) ?? .unknown,
            reportedTotal: usage.total.map(TokenField.reported) ?? .unknown,
            derivedTotal: Inclusion.cursorDerivedTotal(input: input, output: output),
            sourcePath: sourcePath,
            recordType: "plaintext-usage",
            parserVersion: parserVersion,
            coverage: .partial
        )
    }
}

private struct GrokUsage {
    var id: String
    var input: Int64?
    var output: Int64?
    var cached: Int64?
    var reasoning: Int64?
    var total: Int64?
    var model: String?
    var timestamp: Date?
    var isNumericRecord: Bool

    init?(_ dict: [String: Any]) {
        let input = Self.int(dict["input_tokens"] ?? dict["inputTokens"] ?? dict["prompt_tokens"])
        let output = Self.int(dict["output_tokens"] ?? dict["outputTokens"] ?? dict["completion_tokens"])
        let cached = Self.int(dict["cached_tokens"] ?? dict["cache_read_input_tokens"] ?? dict["cached"])
        let reasoning = Self.int(dict["reasoning_tokens"] ?? dict["thoughts"])
        let total = Self.int(dict["total_tokens"] ?? dict["total"])
        guard input != nil || output != nil || total != nil else { return nil }
        // Reject schema/source snippets that mention token field names without numeric usage.
        self.input = input
        self.output = output
        self.cached = cached
        self.reasoning = reasoning
        self.total = total
        self.model = dict["model"] as? String
        self.id = (dict["id"] as? String) ?? (dict["response_id"] as? String) ?? UUID().uuidString
        self.timestamp = nil
        self.isNumericRecord = input != nil || output != nil
    }

    private static func int(_ value: Any?) -> Int64? {
        switch value {
        case let number as Int64: return number
        case let number as Int: return Int64(number)
        case let number as Double: return Int64(number)
        case let number as NSNumber: return number.int64Value
        default: return nil
        }
    }
}
