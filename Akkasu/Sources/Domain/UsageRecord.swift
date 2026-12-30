import Foundation

public struct UsageRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var provider: String
    public var tool: String
    public var sessionId: String
    public var requestId: String
    public var parentId: String?
    public var subagentId: String?
    public var timestamp: Date?
    public var timezone: String
    public var model: String
    public var input: TokenField
    public var cachedInput: TokenField
    public var cacheWrite: TokenField
    public var output: TokenField
    public var reasoning: TokenField
    public var reportedTotal: TokenField
    public var derivedTotal: TokenField
    public var sourcePath: String
    public var recordType: String
    public var parserVersion: String
    public var coverage: Coverage

    public init(
        id: String,
        provider: String,
        tool: String,
        sessionId: String,
        requestId: String,
        parentId: String? = nil,
        subagentId: String? = nil,
        timestamp: Date?,
        timezone: String,
        model: String,
        input: TokenField,
        cachedInput: TokenField,
        cacheWrite: TokenField,
        output: TokenField,
        reasoning: TokenField,
        reportedTotal: TokenField,
        derivedTotal: TokenField,
        sourcePath: String,
        recordType: String,
        parserVersion: String,
        coverage: Coverage
    ) {
        self.id = id
        self.provider = provider
        self.tool = tool
        self.sessionId = sessionId
        self.requestId = requestId
        self.parentId = parentId
        self.subagentId = subagentId
        self.timestamp = timestamp
        self.timezone = timezone
        self.model = model
        self.input = input
        self.cachedInput = cachedInput
        self.cacheWrite = cacheWrite
        self.output = output
        self.reasoning = reasoning
        self.reportedTotal = reportedTotal
        self.derivedTotal = derivedTotal
        self.sourcePath = sourcePath
        self.recordType = recordType
        self.parserVersion = parserVersion
        self.coverage = coverage
    }
}

public struct SourceDiagnostic: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var tool: String
    public var status: SourceStatus
    public var path: String
    public var summary: String
    public var evidence: String

    public init(id: String, tool: String, status: SourceStatus, path: String, summary: String, evidence: String) {
        self.id = id
        self.tool = tool
        self.status = status
        self.path = path
        self.summary = summary
        self.evidence = evidence
    }
}

public struct ReconciliationEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var provider: String
    public var periodStart: String
    public var periodEnd: String
    public var officialInput: Int64?
    public var officialCachedInput: Int64?
    public var officialOutput: Int64?
    public var officialTotal: Int64?
    public var officialCost: String?
    public var note: String

    public init(
        id: String = UUID().uuidString,
        provider: String,
        periodStart: String,
        periodEnd: String,
        officialInput: Int64? = nil,
        officialCachedInput: Int64? = nil,
        officialOutput: Int64? = nil,
        officialTotal: Int64? = nil,
        officialCost: String? = nil,
        note: String = ""
    ) {
        self.id = id
        self.provider = provider
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.officialInput = officialInput
        self.officialCachedInput = officialCachedInput
        self.officialOutput = officialOutput
        self.officialTotal = officialTotal
        self.officialCost = officialCost
        self.note = note
    }
}

public struct ReconciliationDelta: Sendable, Equatable, Identifiable {
    public var id: String { entry.id }
    public var entry: ReconciliationEntry
    public var akkasuInput: TokenField
    public var akkasuCachedInput: TokenField
    public var akkasuOutput: TokenField
    public var akkasuTotal: TokenField
    public var inputDelta: Int64?
    public var cachedInputDelta: Int64?
    public var outputDelta: Int64?
    public var totalDelta: Int64?
}
