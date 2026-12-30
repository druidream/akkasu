import Foundation

public enum CursorAdapter {
    public static let parserVersion = "akkasu-cursor-1"

    public static func defaultStateDB(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }

    public static func scan(stateDB: URL = defaultStateDB(), timezone: TimeZone = .current) -> AdapterResult {
        guard FileManager.default.fileExists(atPath: stateDB.path) else {
            return AdapterResult(
                records: [],
                diagnostics: [
                    SourceDiagnostic(
                        id: "cursor",
                        tool: "cursor",
                        status: .unavailable,
                        path: stateDB.path,
                        summary: "Unavailable",
                        evidence: "Cursor state DB missing"
                    )
                ]
            )
        }

        let sqlite: ReadOnlySQLite
        do {
            sqlite = try ReadOnlySQLite(path: stateDB)
        } catch {
            return AdapterResult(
                records: [],
                diagnostics: [
                    SourceDiagnostic(
                        id: "cursor",
                        tool: "cursor",
                        status: .unavailable,
                        path: stateDB.path,
                        summary: "Unavailable",
                        evidence: "Failed to open Cursor state DB read-only: \(error)"
                    )
                ]
            )
        }

        var composers: [String: ComposerMeta] = [:]
        try? sqlite.forEach("SELECT composerId, createdAt, lastUpdatedAt, isSubagent FROM composerHeaders") { row in
            guard let id = row["composerId"]?.string else { return }
            composers[id] = ComposerMeta(
                createdAt: millisDate(row["createdAt"]?.int64),
                lastUpdatedAt: millisDate(row["lastUpdatedAt"]?.int64),
                isSubagent: (row["isSubagent"]?.int64 ?? 0) != 0,
                model: nil
            )
        }

        try? sqlite.forEach("SELECT key, value FROM cursorDiskKV WHERE key LIKE 'composerData:%'") { row in
            guard let key = row["key"]?.string, let json = jsonObject(row["value"]) else { return }
            let composerId = String(key.dropFirst("composerData:".count))
            var meta = composers[composerId] ?? ComposerMeta(createdAt: nil, lastUpdatedAt: nil, isSubagent: false, model: nil)
            if let modelConfig = json["modelConfig"] as? [String: Any], let model = modelConfig["modelName"] as? String, !model.isEmpty {
                meta.model = model
            }
            if meta.lastUpdatedAt == nil {
                meta.lastUpdatedAt = millisDate(int64(json["lastUpdatedAt"]))
            }
            if meta.createdAt == nil {
                meta.createdAt = millisDate(int64(json["createdAt"]))
            }
            composers[composerId] = meta
        }

        var groups: [String: UsageGroup] = [:]
        var nonzeroWithoutUUID = 0
        var zeroBubbles = 0
        var nonzeroBubbles = 0
        var conflictingGroups = 0

        try? sqlite.forEach("SELECT key, value FROM cursorDiskKV WHERE key LIKE 'bubbleId:%'") { row in
            guard let key = row["key"]?.string, !key.contains("/s:") else { return }
            let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return }
            let composerId = String(parts[1])
            let bubbleId = String(parts[2])
            guard let json = jsonObject(row["value"]) else { return }
            let tokenCount = json["tokenCount"] as? [String: Any]
            let input = int64(tokenCount?["inputTokens"]) ?? 0
            let output = int64(tokenCount?["outputTokens"]) ?? 0
            if input == 0 && output == 0 {
                zeroBubbles += 1
                return
            }
            nonzeroBubbles += 1
            let usageUuid = (json["usageUuid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let createdAt = parseCursorDate(json["createdAt"])
            let model = bubbleModel(json) ?? composers[composerId]?.model
            if let usageUuid {
                let groupKey = "\(composerId)|\(usageUuid)"
                var group = groups[groupKey] ?? UsageGroup(composerId: composerId, usageUuid: usageUuid, pairs: [:], bubbles: [])
                let pair = TokenPair(input: input, output: output)
                group.pairs[pair, default: 0] += 1
                group.bubbles.append(
                    BubbleUsage(
                        bubbleId: bubbleId,
                        input: input,
                        output: output,
                        createdAt: createdAt,
                        model: model
                    )
                )
                groups[groupKey] = group
            } else {
                nonzeroWithoutUUID += 1
                let groupKey = "\(composerId)|bubble:\(bubbleId)"
                groups[groupKey] = UsageGroup(
                    composerId: composerId,
                    usageUuid: nil,
                    pairs: [TokenPair(input: input, output: output): 1],
                    bubbles: [BubbleUsage(bubbleId: bubbleId, input: input, output: output, createdAt: createdAt, model: model)]
                )
            }
        }

        var records: [UsageRecord] = []
        var composersWithUsage = Set<String>()
        for group in groups.values {
            composersWithUsage.insert(group.composerId)
            let meta = composers[group.composerId]
            if group.pairs.count <= 1, let usageUuid = group.usageUuid, let bubble = group.bubbles.first {
                records.append(
                    makeRecord(
                        composerId: group.composerId,
                        requestId: usageUuid,
                        bubble: bubble,
                        meta: meta,
                        timezone: timezone,
                        sourcePath: stateDB.path,
                        recordType: "bubble-usageUuid"
                    )
                )
            } else {
                if group.pairs.count > 1 { conflictingGroups += 1 }
                var seenPairs = Set<String>()
                for bubble in group.bubbles {
                    let pairKey = "\(bubble.bubbleId)"
                    if seenPairs.contains(pairKey) { continue }
                    seenPairs.insert(pairKey)
                    records.append(
                        makeRecord(
                            composerId: group.composerId,
                            requestId: bubble.bubbleId,
                            bubble: bubble,
                            meta: meta,
                            timezone: timezone,
                            sourcePath: stateDB.path,
                            recordType: group.usageUuid == nil ? "bubble-id" : "bubble-conflict"
                        )
                    )
                }
            }
        }

        let composerCount = composers.count
        let missing = max(composerCount - composersWithUsage.count, 0)
        let status: SourceStatus = records.isEmpty ? .unavailable : .partial
        let diagnostic = SourceDiagnostic(
            id: "cursor",
            tool: "cursor",
            status: status,
            path: stateDB.path,
            summary: "\(records.count) usage records from \(composersWithUsage.count)/\(composerCount) composers",
            evidence: "Nonzero tokenCount is per generation; dedup by usageUuid. Cache unknown. Zero token bubbles ignored: \(zeroBubbles). Nonzero bubbles: \(nonzeroBubbles). Missing uuid: \(nonzeroWithoutUUID). Conflicting uuid groups: \(conflictingGroups). Composers without readable tokens: \(missing). costInCents is not tokens."
        )
        return AdapterResult(records: records, diagnostics: [diagnostic])
    }

    private static func makeRecord(
        composerId: String,
        requestId: String,
        bubble: BubbleUsage,
        meta: ComposerMeta?,
        timezone: TimeZone,
        sourcePath: String,
        recordType: String
    ) -> UsageRecord {
        let timestamp = bubble.createdAt ?? meta?.lastUpdatedAt ?? meta?.createdAt
        let coverage: Coverage = (bubble.createdAt == nil || bubble.model == nil) ? .partial : .partial
        let input = TokenField.reported(bubble.input)
        let output = TokenField.reported(bubble.output)
        return UsageRecord(
            id: "cursor:\(composerId):\(requestId)",
            provider: "cursor",
            tool: "cursor",
            sessionId: composerId,
            requestId: requestId,
            parentId: nil,
            subagentId: meta?.isSubagent == true ? composerId : nil,
            timestamp: timestamp,
            timezone: timezone.identifier,
            model: bubble.model ?? meta?.model ?? "unknown",
            input: input,
            cachedInput: .unknown,
            cacheWrite: .unknown,
            output: output,
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: Inclusion.cursorDerivedTotal(input: input, output: output),
            sourcePath: sourcePath,
            recordType: recordType,
            parserVersion: parserVersion,
            coverage: coverage
        )
    }

    private static func jsonObject(_ value: SQLiteValue?) -> [String: Any]? {
        guard let data = value?.data ?? value?.string?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let number as Int64: return number
        case let number as Int: return Int64(number)
        case let number as Double: return Int64(number)
        case let number as NSNumber: return number.int64Value
        case let text as String: return Int64(text)
        default: return nil
        }
    }

    private static func millisDate(_ value: Int64?) -> Date? {
        guard let value, value > 0 else { return nil }
        if value > 10_000_000_000 {
            return Date(timeIntervalSince1970: TimeInterval(value) / 1000)
        }
        return Date(timeIntervalSince1970: TimeInterval(value))
    }

    private static func parseCursorDate(_ value: Any?) -> Date? {
        if let millis = int64(value) { return millisDate(millis) }
        guard let text = value as? String else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }

    private static func bubbleModel(_ json: [String: Any]) -> String? {
        if let modelInfo = json["modelInfo"] as? [String: Any], let name = modelInfo["modelName"] as? String, !name.isEmpty {
            return name
        }
        if let name = json["modelType"] as? String, !name.isEmpty { return name }
        return nil
    }
}

private struct ComposerMeta {
    var createdAt: Date?
    var lastUpdatedAt: Date?
    var isSubagent: Bool
    var model: String?
}

private struct TokenPair: Hashable {
    var input: Int64
    var output: Int64
}

private struct BubbleUsage {
    var bubbleId: String
    var input: Int64
    var output: Int64
    var createdAt: Date?
    var model: String?
}

private struct UsageGroup {
    var composerId: String
    var usageUuid: String?
    var pairs: [TokenPair: Int]
    var bubbles: [BubbleUsage]
}
