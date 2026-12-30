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
                    if let json = decodeJSON(data) {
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

        let transcripts = probeTranscripts(root: root, records: &records)
        let hostStore = probeHostStore(root: root)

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
                        evidence: "Probed \(probed) sessions. No plaintext numeric usage records. Binary/non-UTF8 blobs with usage-like bytes: \(encryptedOrBinary). Transcripts: \(transcripts.files) files, \(transcripts.needles) usage-like strings, \(transcripts.numeric) numeric usage objects. Host store keys probed: \(hostStore). Encryption key values were not read. Totals are not guessed."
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

    private static func decodeJSON(_ data: Data) -> Any? {
        if let json = try? JSONSerialization.jsonObject(with: data) {
            return json
        }
        guard data.count > 4 else { return nil }
        let length = data.prefix(4).withUnsafeBytes { raw -> UInt32 in
            raw.load(as: UInt32.self).bigEndian
        }
        let payloadStart = 4
        let payloadEnd = payloadStart + Int(length)
        guard length > 0, payloadEnd <= data.count else { return nil }
        let payload = data.subdata(in: payloadStart..<payloadEnd)
        return try? JSONSerialization.jsonObject(with: payload)
    }

    private static func probeTranscripts(root: URL, records: inout [UsageRecord]) -> (files: Int, needles: Int, numeric: Int) {
        let projects = root.appendingPathComponent("agent-host-daemon/projects")
        guard let enumerator = FileManager.default.enumerator(at: projects, includingPropertiesForKeys: nil) else {
            return (0, 0, 0)
        }
        var files = 0
        var needles = 0
        var numeric = 0
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            files += 1
            try? LineReader.forEachLine(at: url) { line in
                if containsUsageNeedle(Data(line.utf8)) {
                    needles += 1
                }
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data)
                else { return }
                for usage in extractUsage(json) where usage.isNumericRecord {
                    numeric += 1
                    records.append(
                        makeRecord(
                            sessionId: url.deletingPathExtension().lastPathComponent,
                            usage: usage,
                            sourcePath: url.path
                        )
                    )
                }
            }
        }
        return (files, needles, numeric)
    }

    private static func probeHostStore(root: URL) -> String {
        let db = root.appendingPathComponent("agent-host-daemon/data.sqlite")
        guard FileManager.default.fileExists(atPath: db.path), let sqlite = try? ReadOnlySQLite(path: db) else {
            return "missing"
        }
        var keys = 0
        var encryptionKeyNames = 0
        for table in ["ItemTable", "cursorDiskKV"] {
            try? sqlite.forEach("SELECT key FROM \(table)") { row in
                keys += 1
                if let key = row["key"]?.string, key.localizedCaseInsensitiveContains("blobEncryptionKey") {
                    encryptionKeyNames += 1
                }
            }
        }
        return "keys=\(keys) blobEncryptionKey_names=\(encryptionKeyNames)"
    }

    private static func containsUsageNeedle(_ data: Data) -> Bool {
        let needles = ["input_tokens", "output_tokens", "tokenCount", "prompt_tokens"]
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
