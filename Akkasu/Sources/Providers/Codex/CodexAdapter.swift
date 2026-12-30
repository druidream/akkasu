import Foundation

public enum CodexAdapter {
    public static let parserVersion = "akkasu-codex-1"

    public static func defaultHome(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".codex")
    }

    public static func scan(
        codexHome: URL = defaultHome(),
        timezone: TimeZone = .current
    ) -> AdapterResult {
        let sessions = codexHome.appendingPathComponent("sessions")
        let archives = codexHome.appendingPathComponent("archived_sessions")
        guard FileManager.default.fileExists(atPath: sessions.path) || FileManager.default.fileExists(atPath: archives.path) else {
            return AdapterResult(
                records: [],
                diagnostics: [
                    SourceDiagnostic(
                        id: "codex",
                        tool: "codex",
                        status: .unavailable,
                        path: sessions.path,
                        summary: "Unavailable",
                        evidence: "Codex sessions directory missing"
                    )
                ]
            )
        }

        let threads = loadThreads(codexHome.appendingPathComponent("state_5.sqlite"))
        let zstdAvailable = ZstdReader.executable() != nil
        var files = rolloutFiles(in: sessions)
        files.append(contentsOf: rolloutFiles(in: archives))
        files.sort { $0.path < $1.path }

        var records: [UsageRecord] = []
        var seen = Set<String>()
        var plainFiles = 0
        var zstFiles = 0
        var filesWithUsage = 0
        var filesWithoutUsage = 0
        var parseErrors = 0
        var skippedZst = 0
        var duplicateResponses = 0
        var threadMismatch = 0
        var threadMatch = 0

        for file in files {
            if file.path.hasSuffix(".jsonl.zst") {
                zstFiles += 1
                if !zstdAvailable {
                    skippedZst += 1
                    continue
                }
            } else {
                plainFiles += 1
            }

            let scanned: FileScan
            do {
                scanned = try scanFile(file, threads: threads, timezone: timezone, seen: &seen)
            } catch {
                parseErrors += 1
                continue
            }
            records.append(contentsOf: scanned.records)
            parseErrors += scanned.parseErrors
            duplicateResponses += scanned.duplicates
            if scanned.records.isEmpty {
                filesWithoutUsage += 1
            } else {
                filesWithUsage += 1
            }
            if let matched = scanned.threadMatched {
                if matched { threadMatch += 1 } else { threadMismatch += 1 }
            }
        }

        let status: SourceStatus
        if records.isEmpty {
            status = .unavailable
        } else if filesWithoutUsage > 0 || parseErrors > 0 || skippedZst > 0 || threadMismatch > 0 {
            status = .partial
        } else {
            status = .complete
        }

        let diagnostic = SourceDiagnostic(
            id: "codex",
            tool: "codex",
            status: status,
            path: sessions.path,
            summary: "\(records.count) usage records from \(filesWithUsage) rollouts",
            evidence: "plain=\(plainFiles) zst=\(zstFiles) skipped_zst=\(skippedZst) files_without_usage=\(filesWithoutUsage) parse_errors=\(parseErrors) duplicate_response_id=\(duplicateResponses) thread_match=\(threadMatch) thread_mismatch=\(threadMismatch). Incremental usage is summed; turn_token_usage and thread_token_usage are cumulative. Cached input is included in input. Reasoning is included in output. threads.tokens_used is not the ledger source."
        )
        return AdapterResult(records: records, diagnostics: [diagnostic])
    }

    private static func rolloutFiles(in root: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path),
              let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return [] }
        var jsonl: [String: URL] = [:]
        var zst: [String: URL] = [:]
        for case let url as URL in enumerator {
            let path = url.path
            if path.hasSuffix(".jsonl.zst") {
                zst[String(path.dropLast(4))] = url
            } else if path.hasSuffix(".jsonl") {
                jsonl[path] = url
            }
        }
        var files = Array(jsonl.values)
        for (stem, url) in zst where jsonl[stem] == nil {
            files.append(url)
        }
        return files
    }

    private static func scanFile(
        _ file: URL,
        threads: ThreadIndex,
        timezone: TimeZone,
        seen: inout Set<String>
    ) throws -> FileScan {
        var records: [UsageRecord] = []
        var parseErrors = 0
        var duplicates = 0
        var lastThreadTotal: Int64?
        var usageSum: Int64 = 0
        var sawUsage = false

        let consume: (String) throws -> Void = { line in
            guard line.contains("\"token_usage_record\"") else { return }
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (object["type"] as? String) == "token_usage_record",
                  let payload = object["payload"] as? [String: Any],
                  let usage = payload["usage"] as? [String: Any]
            else {
                parseErrors += 1
                return
            }

            let threadId = string(payload["thread_id"]) ?? string(payload["session_id"]) ?? file.deletingPathExtension().lastPathComponent
            let responseId = string(payload["response_id"])
            let turnId = string(payload["turn_id"])
            let ordinal = int64(object["ordinal"]).map(String.init)
            let requestId = responseId ?? [turnId, ordinal].compactMap { $0 }.joined(separator: ":")
            guard !requestId.isEmpty else {
                parseErrors += 1
                return
            }
            let dedupKey = responseId ?? "\(threadId):\(requestId)"
            if seen.contains(dedupKey) {
                duplicates += 1
                return
            }
            seen.insert(dedupKey)

            let inputValue = int64(usage["input_tokens"])
            let outputValue = int64(usage["output_tokens"])
            let cachedValue = int64(usage["cached_input_tokens"])
            let cacheWriteValue = int64(usage["cache_write_input_tokens"])
            let reasoningValue = int64(usage["reasoning_output_tokens"])
            let totalValue = int64(usage["total_tokens"])
            let input = inputValue.map(TokenField.reported) ?? .unknown
            let output = outputValue.map(TokenField.reported) ?? .unknown
            let cached = cachedValue.map(TokenField.reported) ?? .unknown
            let cacheWrite = cacheWriteValue.map(TokenField.reported) ?? .unknown
            let reasoning = reasoningValue.map(TokenField.reported) ?? .unknown
            let reportedTotal = totalValue.map(TokenField.reported) ?? .unknown
            let derived = Inclusion.codexDerivedTotal(input: input, output: output)
            let timestamp = parseTimestamp(object["timestamp"] as? String)
            let meta = threads.meta[threadId]
            let parentId = threads.parents[threadId] ?? meta?.attachedParent
            let isChild = parentId != nil || meta?.threadSource == "subagent" || meta?.threadSource == "guardian_review"
            let model = string(payload["model"]) ?? meta?.model ?? "unknown"
            let coverage: Coverage = (timestamp != nil && input.isKnown && output.isKnown) ? .complete : .partial

            records.append(
                UsageRecord(
                    id: "codex:\(threadId):\(requestId)",
                    provider: "openai",
                    tool: "codex",
                    sessionId: threadId,
                    requestId: requestId,
                    parentId: parentId,
                    subagentId: isChild ? threadId : nil,
                    timestamp: timestamp,
                    timezone: timezone.identifier,
                    model: model,
                    input: input,
                    cachedInput: cached,
                    cacheWrite: cacheWrite,
                    output: output,
                    reasoning: reasoning,
                    reportedTotal: reportedTotal,
                    derivedTotal: derived,
                    sourcePath: file.path,
                    recordType: file.path.hasSuffix(".zst") ? "token_usage_record-zst" : "token_usage_record",
                    parserVersion: parserVersion,
                    coverage: coverage
                )
            )
            sawUsage = true
            if let totalValue {
                usageSum += totalValue
            } else if let derivedValue = derived.value {
                usageSum += derivedValue
            }
            if let threadUsage = payload["thread_token_usage"] as? [String: Any],
               let threadTotal = int64(threadUsage["total_tokens"]) {
                lastThreadTotal = threadTotal
            }
        }

        if file.path.hasSuffix(".jsonl.zst") {
            try ZstdReader.forEachLine(at: file, body: consume)
        } else {
            try LineReader.forEachLine(at: file, body: consume)
        }

        let threadMatched: Bool?
        if sawUsage, let lastThreadTotal {
            threadMatched = lastThreadTotal == usageSum
        } else {
            threadMatched = nil
        }
        return FileScan(
            records: records,
            parseErrors: parseErrors,
            duplicates: duplicates,
            threadMatched: threadMatched
        )
    }

    private static func loadThreads(_ state: URL) -> ThreadIndex {
        var index = ThreadIndex()
        guard FileManager.default.fileExists(atPath: state.path),
              let sqlite = try? ReadOnlySQLite(path: state)
        else { return index }
        try? sqlite.forEach("SELECT id, model, thread_source, attached_thread_parent_id FROM threads") { row in
            guard let id = row["id"]?.string else { return }
            index.meta[id] = ThreadMeta(
                model: row["model"]?.string,
                threadSource: row["thread_source"]?.string,
                attachedParent: row["attached_thread_parent_id"]?.string
            )
        }
        try? sqlite.forEach("SELECT parent_thread_id, child_thread_id FROM thread_spawn_edges") { row in
            guard let parent = row["parent_thread_id"]?.string, let child = row["child_thread_id"]?.string else { return }
            index.parents[child] = parent
        }
        return index
    }

    private static func parseTimestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: value)
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let number as Int64: return number
        case let number as Int: return Int64(number)
        case let number as Double: return Int64(number)
        case let number as NSNumber: return number.int64Value
        default: return nil
        }
    }
}

private struct FileScan {
    var records: [UsageRecord]
    var parseErrors: Int
    var duplicates: Int
    var threadMatched: Bool?
}

private struct ThreadMeta {
    var model: String?
    var threadSource: String?
    var attachedParent: String?
}

private struct ThreadIndex {
    var meta: [String: ThreadMeta] = [:]
    var parents: [String: String] = [:]
}
