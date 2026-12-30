import Foundation

public struct AdapterResult: Sendable {
    public var records: [UsageRecord]
    public var diagnostics: [SourceDiagnostic]
}

enum AntigravityFields {
    static let model = 1
    static let input = 2
    static let output = 3
    static let cacheWrite = 4
    static let cacheRead = 5
    static let messageId = 7
    static let responseId = 11
    static let stepCreatedAt = 1
    static let stepModelUsage = 9
    static let stepRetryInfos = 28
    static let genInner = 1
    static let genUsage = 4
    static let genRetryInfos = 17
    static let genModelName = 19
    static let genModelDisplay = 21
    static let retryUsage = 2
    static let tsSeconds = 1
    static let planner = 15
    static let checkpoint = 23
}

struct AntigravityUsage {
    var modelEnum: Int64?
    var input: Int64?
    var output: Int64?
    var cacheWrite: Int64?
    var cacheRead: Int64?
    var messageId: String?
    var responseId: String?

    var hasTokenFields: Bool {
        input != nil || output != nil || cacheRead != nil || cacheWrite != nil
    }

    func dedupKey(fallback: String) -> String {
        messageId ?? responseId ?? fallback
    }
}

public enum AntigravityAdapter {
    public static let parserVersion = "akkasu-antigravity-1"

    public static func scan(geminiHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini"), timezone: TimeZone = .current) -> AdapterResult {
        var records: [UsageRecord] = []
        var diagnostics: [SourceDiagnostic] = []
        var seen = Set<String>()
        let roots = [
            ("desktop", "antigravity"),
            ("ide", "antigravity-ide"),
            ("cli", "antigravity-cli")
        ]
        for (source, dirname) in roots {
            let root = geminiHome.appendingPathComponent(dirname)
            let conversations = root.appendingPathComponent("conversations")
            if !FileManager.default.fileExists(atPath: conversations.path) {
                diagnostics.append(
                    SourceDiagnostic(
                        id: "antigravity-\(source)",
                        tool: "antigravity-\(source)",
                        status: .unavailable,
                        path: root.path,
                        summary: "Unavailable",
                        evidence: "Directory missing: \(root.path)"
                    )
                )
                continue
            }
            let dbs = ((try? FileManager.default.contentsOfDirectory(at: conversations, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "db" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            var sessionCount = 0
            var missingSessions = 0
            var parseErrors = 0
            for db in dbs {
                sessionCount += 1
                let scanned = scanConversation(db: db, source: source, timezone: timezone, seen: &seen)
                records.append(contentsOf: scanned.records)
                if scanned.missing { missingSessions += 1 }
                parseErrors += scanned.parseErrors
            }
            diagnostics.append(
                SourceDiagnostic(
                    id: "antigravity-\(source)",
                    tool: "antigravity-\(source)",
                    status: missingSessions == 0 && parseErrors == 0 ? .complete : .partial,
                    path: conversations.path,
                    summary: "\(sessionCount) sessions, \(missingSessions) incomplete, \(parseErrors) parse errors",
                    evidence: "ModelUsageStats input excludes cache read; total = input + cache read + output; dedup by message_id"
                )
            )
        }
        return AdapterResult(records: records, diagnostics: diagnostics)
    }

    static func parseUsage(_ data: Data?) -> AntigravityUsage {
        var usage = AntigravityUsage()
        guard let data, let fields = try? Protobuf.parse(data) else { return usage }
        usage.modelEnum = Protobuf.varint(fields, AntigravityFields.model)
        usage.input = Protobuf.varint(fields, AntigravityFields.input)
        usage.output = Protobuf.varint(fields, AntigravityFields.output)
        usage.cacheWrite = Protobuf.varint(fields, AntigravityFields.cacheWrite)
        usage.cacheRead = Protobuf.varint(fields, AntigravityFields.cacheRead)
        usage.messageId = Protobuf.string(fields, AntigravityFields.messageId)
        usage.responseId = Protobuf.string(fields, AntigravityFields.responseId)
        return usage
    }

    private static func scanConversation(db: URL, source: String, timezone: TimeZone, seen: inout Set<String>) -> (records: [UsageRecord], missing: Bool, parseErrors: Int) {
        var records: [UsageRecord] = []
        var missing = false
        var parseErrors = 0
        let sessionId = db.deletingPathExtension().lastPathComponent
        let sqlite: ReadOnlySQLite
        do {
            sqlite = try ReadOnlySQLite(path: db)
        } catch {
            return ([], true, 1)
        }
        let maps = loadModelMaps(sqlite)
        do {
            try sqlite.forEach("SELECT idx, step_type, metadata FROM steps WHERE step_type IN (15, 23)") { row in
                let idx = row["idx"]?.int64 ?? 0
                guard let metadata = row["metadata"]?.data, !metadata.isEmpty else {
                    missing = true
                    return
                }
                let fields: [ProtoField]
                do {
                    fields = try Protobuf.parse(metadata)
                } catch {
                    parseErrors += 1
                    missing = true
                    return
                }
                let timestamp = parseTimestamp(Protobuf.message(fields, AntigravityFields.stepCreatedAt))
                let primary = parseUsage(Protobuf.message(fields, AntigravityFields.stepModelUsage))
                var retries: [AntigravityUsage] = []
                for retryBlob in Protobuf.messages(fields, AntigravityFields.stepRetryInfos) {
                    if let retryFields = try? Protobuf.parse(retryBlob) {
                        retries.append(parseUsage(Protobuf.message(retryFields, AntigravityFields.retryUsage)))
                    } else {
                        parseErrors += 1
                    }
                }
                if primary.hasTokenFields {
                    consider(
                        usage: primary,
                        fallback: "\(source):\(sessionId):step:\(idx):primary",
                        sessionId: sessionId,
                        timestamp: timestamp,
                        model: modelLabel(primary, maps: maps),
                        sourcePath: db.path,
                        recordType: "step-primary",
                        timezone: timezone,
                        seen: &seen,
                        records: &records
                    )
                    for retry in retries {
                        let key = retry.dedupKey(fallback: "")
                        if !key.isEmpty { seen.insert(key) }
                    }
                } else {
                    var counted = false
                    for (retryIndex, retry) in retries.enumerated() where retry.hasTokenFields {
                        counted = true
                        consider(
                            usage: retry,
                            fallback: "\(source):\(sessionId):step:\(idx):retry:\(retryIndex)",
                            sessionId: sessionId,
                            timestamp: timestamp,
                            model: modelLabel(retry, maps: maps),
                            sourcePath: db.path,
                            recordType: "step-retry",
                            timezone: timezone,
                            seen: &seen,
                            records: &records
                        )
                    }
                    if !counted { missing = true }
                }
            }
        } catch {
            parseErrors += 1
            missing = true
        }

        do {
            try sqlite.forEach("SELECT idx, data FROM gen_metadata") { row in
                let idx = row["idx"]?.int64 ?? 0
                guard let blob = row["data"]?.data, !blob.isEmpty else {
                    missing = true
                    return
                }
                guard let outer = try? Protobuf.parse(blob),
                      let inner = Protobuf.message(outer, AntigravityFields.genInner),
                      let innerFields = try? Protobuf.parse(inner)
                else {
                    parseErrors += 1
                    missing = true
                    return
                }
                let usage = parseUsage(Protobuf.message(innerFields, AntigravityFields.genUsage))
                if usage.hasTokenFields {
                    consider(
                        usage: usage,
                        fallback: "\(source):\(sessionId):gen:\(idx)",
                        sessionId: sessionId,
                        timestamp: nil,
                        model: modelLabel(usage, maps: maps),
                        sourcePath: db.path,
                        recordType: "gen-metadata",
                        timezone: timezone,
                        seen: &seen,
                        records: &records
                    )
                } else {
                    missing = true
                }
                for (retryIndex, retryBlob) in Protobuf.messages(innerFields, AntigravityFields.genRetryInfos).enumerated() {
                    guard let retryFields = try? Protobuf.parse(retryBlob) else {
                        parseErrors += 1
                        continue
                    }
                    let retry = parseUsage(Protobuf.message(retryFields, AntigravityFields.retryUsage))
                    if retry.hasTokenFields {
                        consider(
                            usage: retry,
                            fallback: "\(source):\(sessionId):gen:\(idx):retry:\(retryIndex)",
                            sessionId: sessionId,
                            timestamp: nil,
                            model: modelLabel(retry, maps: maps),
                            sourcePath: db.path,
                            recordType: "gen-retry",
                            timezone: timezone,
                            seen: &seen,
                            records: &records
                        )
                    }
                }
            }
        } catch {
            parseErrors += 1
        }
        return (records, missing, parseErrors)
    }

    private static func consider(
        usage: AntigravityUsage,
        fallback: String,
        sessionId: String,
        timestamp: Date?,
        model: String,
        sourcePath: String,
        recordType: String,
        timezone: TimeZone,
        seen: inout Set<String>,
        records: inout [UsageRecord]
    ) {
        let key = usage.dedupKey(fallback: fallback)
        if seen.contains(key) { return }
        seen.insert(key)
        let any = usage.hasTokenFields
        let input = Inclusion.proto3Count(usage.input, anyTokenFieldPresent: any)
        let output = Inclusion.proto3Count(usage.output, anyTokenFieldPresent: any)
        let cached = Inclusion.proto3Count(usage.cacheRead, anyTokenFieldPresent: any)
        let cacheWrite = usage.cacheWrite.map(TokenField.reported) ?? (any ? TokenField.reported(0) : .unknown)
        let derived = Inclusion.antigravityDerivedTotal(input: input, cachedInput: cached, output: output)
        records.append(
            UsageRecord(
                id: "antigravity:\(sessionId):\(key)",
                provider: "google",
                tool: "antigravity",
                sessionId: sessionId,
                requestId: key,
                timestamp: timestamp,
                timezone: timezone.identifier,
                model: model,
                input: input,
                cachedInput: cached,
                cacheWrite: cacheWrite,
                output: output,
                reasoning: .unknown,
                reportedTotal: .unknown,
                derivedTotal: derived,
                sourcePath: sourcePath,
                recordType: recordType,
                parserVersion: parserVersion,
                coverage: timestamp == nil ? .partial : .complete
            )
        )
    }

    private static func parseTimestamp(_ data: Data?) -> Date? {
        guard let data, let fields = try? Protobuf.parse(data), let seconds = Protobuf.varint(fields, AntigravityFields.tsSeconds) else {
            return nil
        }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    private static func loadModelMaps(_ sqlite: ReadOnlySQLite) -> (names: [Int64: String], displays: [Int64: String], fallback: String?) {
        var names: [Int64: String] = [:]
        var displays: [Int64: String] = [:]
        var counts: [String: Int] = [:]
        try? sqlite.forEach("SELECT data FROM gen_metadata") { row in
            guard let blob = row["data"]?.data,
                  let outer = try? Protobuf.parse(blob),
                  let inner = Protobuf.message(outer, AntigravityFields.genInner),
                  let fields = try? Protobuf.parse(inner)
            else { return }
            let usage = parseUsage(Protobuf.message(fields, AntigravityFields.genUsage))
            let name = Protobuf.string(fields, AntigravityFields.genModelName)
            let display = Protobuf.string(fields, AntigravityFields.genModelDisplay)
            let label = name ?? display
            if let model = usage.modelEnum {
                if let name, names[model] == nil { names[model] = name }
                if let display, displays[model] == nil { displays[model] = display }
            }
            if let label { counts[label, default: 0] += 1 }
        }
        let fallback = counts.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key > rhs.key }
            return lhs.value < rhs.value
        }?.key
        return (names, displays, fallback)
    }

    private static func modelLabel(_ usage: AntigravityUsage, maps: (names: [Int64: String], displays: [Int64: String], fallback: String?)) -> String {
        if let model = usage.modelEnum {
            if let name = maps.names[model] { return name }
            if let display = maps.displays[model] { return display }
            return "model-\(model)"
        }
        return maps.fallback ?? "unknown"
    }
}
