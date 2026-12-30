import XCTest
@testable import AkkasuCore

final class AccountingContractTests: XCTestCase {
    func testAntigravityInclusionExcludesNothingFromCacheAndDoesNotTreatMissingCacheAsUnknownWhenOtherTokensExist() {
        let input = TokenField.reported(10)
        let cached = Inclusion.proto3Count(nil, anyTokenFieldPresent: true)
        let output = TokenField.reported(4)
        XCTAssertEqual(cached, .reported(0))
        XCTAssertEqual(Inclusion.antigravityDerivedTotal(input: input, cachedInput: cached, output: output), .derived(14))
        XCTAssertEqual(Inclusion.cacheHitRatio(input: input, cachedInput: cached), 0)
    }

    func testUnknownIsNotZero() {
        XCTAssertEqual(TokenField.unknown.display, "Unknown")
        XCTAssertNil(Inclusion.cacheHitRatio(input: .reported(10), cachedInput: .unknown))
        XCTAssertEqual(Inclusion.cursorDerivedTotal(input: .reported(10), output: .reported(2)), .derived(12))
    }

    func testCodexDoesNotAddCachedOrReasoningTwice() {
        let total = Inclusion.codexDerivedTotal(input: .reported(100), output: .reported(20))
        XCTAssertEqual(total, .derived(120))
    }

    func testCodexAndAntigravityNormalizeCacheHitAndTotalSeparately() throws {
        XCTAssertEqual(Inclusion.codexDerivedTotal(input: .reported(100), output: .reported(20)), .derived(120))
        XCTAssertEqual(Inclusion.codexCacheHitRatio(input: .reported(100), cachedInput: .reported(80)), 0.8)
        XCTAssertEqual(Inclusion.antigravityDerivedTotal(input: .reported(100), cachedInput: .reported(80), output: .reported(20)), .derived(200))
        XCTAssertEqual(Inclusion.cacheHitRatio(input: .reported(100), cachedInput: .reported(80))!, 80.0 / 180.0, accuracy: 0.0000001)

        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let conversations = home.appendingPathComponent("gemini/antigravity/conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        let usage = FixtureSupport.usageBlob(input: 100, output: 20, cacheRead: 80, messageId: "bot-norm")
        try FixtureSupport.writeConversation(
            db: conversations.appendingPathComponent("session-norm.db"),
            steps: [(1, 15, FixtureSupport.stepMetadata(seconds: 1_700_000_000, usage: usage))],
            gens: [FixtureSupport.genBlob(usage: usage)]
        )
        let agy = AntigravityAdapter.scan(geminiHome: home.appendingPathComponent("gemini"), timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(agy.records.count, 1)
        XCTAssertEqual(agy.records[0].derivedTotal, .derived(200))
        let agySnapshot = Aggregation.snapshot(records: agy.records, diagnostics: [], reconciliation: [], timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(agySnapshot.cacheHitRatio!, 80.0 / 180.0, accuracy: 0.0000001)
        XCTAssertEqual(agySnapshot.byProvider.first?.cacheHitRatio ?? -1, 80.0 / 180.0, accuracy: 0.0000001)

        let sessions = home.appendingPathComponent("codex/sessions")
        try FixtureSupport.writeCodexRollout(
            file: sessions.appendingPathComponent("rollout-norm.jsonl"),
            records: [
                FixtureSupport.codexUsageRecord(threadId: "t-norm", responseId: "r-norm", timestamp: "2026-12-30T01:00:00Z", input: 100, cached: 80, output: 20, reasoning: 0, threadTotal: 120)
            ]
        )
        let codex = CodexAdapter.scan(codexHome: home.appendingPathComponent("codex"), timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(codex.records.count, 1)
        XCTAssertEqual(codex.records[0].derivedTotal, .derived(120))
        let codexSnapshot = Aggregation.snapshot(records: codex.records, diagnostics: [], reconciliation: [], timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(codexSnapshot.cacheHitRatio, 0.8)
    }

    func testGeminiThoughtsAreNotAddedToOutput() {
        let total = Inclusion.geminiDerivedTotal(input: .reported(80), output: .reported(10), thoughts: .reported(5))
        XCTAssertEqual(total, .derived(95))
    }

    func testAntigravityDedupAndCheckpointPrimaryWins() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let conversations = home.appendingPathComponent("antigravity/conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        let usage = FixtureSupport.usageBlob(input: 100, output: 10, cacheRead: 50, messageId: "bot-1")
        let retry = FixtureSupport.usageBlob(input: 7, output: 1, cacheRead: 0, messageId: "bot-retry")
        let db = conversations.appendingPathComponent("session-a.db")
        try FixtureSupport.writeConversation(
            db: db,
            steps: [
                (1, 15, FixtureSupport.stepMetadata(seconds: 1_700_000_000, usage: usage)),
                (2, 23, FixtureSupport.stepMetadata(seconds: 1_700_000_100, usage: usage, retries: [retry]))
            ],
            gens: [FixtureSupport.genBlob(usage: usage)]
        )
        let result = AntigravityAdapter.scan(geminiHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records[0].input, .reported(100))
        XCTAssertEqual(result.records[0].cachedInput, .reported(50))
        XCTAssertEqual(result.records[0].derivedTotal, .derived(160))
    }

    func testAntigravityRetryOnlyCheckpointStillCounts() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let conversations = home.appendingPathComponent("antigravity/conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        let retry = FixtureSupport.usageBlob(input: 7, output: 1, cacheRead: 3, messageId: "bot-retry")
        let db = conversations.appendingPathComponent("session-b.db")
        try FixtureSupport.writeConversation(
            db: db,
            steps: [
                (1, 23, FixtureSupport.stepMetadata(seconds: 1_700_000_000, usage: nil, retries: [retry]))
            ],
            gens: []
        )
        let result = AntigravityAdapter.scan(geminiHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records[0].derivedTotal, .derived(11))
    }

    func testAntigravityMissingTokenFieldsStayIncomplete() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let conversations = home.appendingPathComponent("antigravity/conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        let usage = FixtureSupport.usageBlob(model: 1319, input: nil, output: nil, cacheRead: nil, messageId: nil)
        let db = conversations.appendingPathComponent("session-c.db")
        try FixtureSupport.writeConversation(
            db: db,
            steps: [(1, 15, FixtureSupport.stepMetadata(seconds: 1_700_000_000, usage: usage))],
            gens: [FixtureSupport.genBlob(usage: usage)]
        )
        let result = AntigravityAdapter.scan(geminiHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 0)
        XCTAssertEqual(result.diagnostics.first { $0.tool == "antigravity-desktop" }?.status, .partial)
    }

    func testCursorDedupUsageUuidAndIgnoresZeroBubbles() throws {
        let dir = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("state.vscdb")
        try FixtureSupport.writeCursorDB(
            db: db,
            composers: [("comp-1", 1_700_000_000_000, 1_700_000_100_000, false, "composer-2")],
            bubbles: [
                ("comp-1", "b1", ["type": 2, "usageUuid": "u1", "tokenCount": ["inputTokens": 100, "outputTokens": 5], "createdAt": "2026-01-15T01:00:00.000Z"]),
                ("comp-1", "b2", ["type": 2, "usageUuid": "u1", "tokenCount": ["inputTokens": 0, "outputTokens": 0]]),
                ("comp-1", "b3", ["type": 2, "usageUuid": "u2", "tokenCount": ["inputTokens": 40, "outputTokens": 2], "createdAt": "2026-01-15T02:00:00.000Z"]),
                ("comp-1", "b4", ["type": 1, "tokenCount": ["inputTokens": 0, "outputTokens": 0]])
            ]
        )
        let result = CursorAdapter.scan(stateDB: db, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 2)
        XCTAssertEqual(Set(result.records.map(\.requestId)), Set(["u1", "u2"]))
        XCTAssertTrue(result.records.allSatisfy { $0.cachedInput.kind == .unknown })
        XCTAssertNil(Aggregation.snapshot(records: result.records, diagnostics: result.diagnostics, reconciliation: [], timeZone: TimeZone(secondsFromGMT: 0)!).cacheHitRatio)
        XCTAssertEqual(result.records.map(\.derivedTotal.value).compactMap { $0 }.reduce(0, +), 147)
    }

    func testCursorCumulativeWouldOvercountIfLastBubbleWereUsedAsThreadTotal() throws {
        let dir = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("state.vscdb")
        try FixtureSupport.writeCursorDB(
            db: db,
            composers: [("comp-2", 1_700_000_000_000, 1_700_000_100_000, false, nil)],
            bubbles: [
                ("comp-2", "b1", ["type": 2, "usageUuid": "a", "tokenCount": ["inputTokens": 10, "outputTokens": 1]]),
                ("comp-2", "b2", ["type": 2, "usageUuid": "b", "tokenCount": ["inputTokens": 30, "outputTokens": 1]]),
                ("comp-2", "b3", ["type": 2, "usageUuid": "c", "tokenCount": ["inputTokens": 20, "outputTokens": 1]])
            ]
        )
        let result = CursorAdapter.scan(stateDB: db, timezone: TimeZone(secondsFromGMT: 0)!)
        let inputSum = result.records.compactMap(\.input.value).reduce(0, +)
        XCTAssertEqual(inputSum, 60)
        XCTAssertNotEqual(inputSum, 20)
    }

    func testGrokUnavailableWhenNoPlaintextUsage() throws {
        let root = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = root.appendingPathComponent("agent-host-daemon/sessions/sess-1")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try FixtureSupport.writeGrokSession(db: session.appendingPathComponent("session.sqlite"), value: Data([0x00, 0xFF, 0x10, 0x80]))
        let result = GrokBuildAdapter.scan(root: root)
        XCTAssertTrue(result.records.isEmpty)
        XCTAssertEqual(result.diagnostics.first?.status, .unavailable)
        XCTAssertEqual(result.diagnostics.first?.summary, "Unavailable")
    }

    func testRescanDoesNotInflateTotals() throws {
        let dir = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LedgerStore(directory: dir.appendingPathComponent("ledger"))
        let record = UsageRecord(
            id: "antigravity:s:bot-1",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "bot-1",
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            timezone: "UTC",
            model: "gemini-test",
            input: .reported(10),
            cachedInput: .reported(5),
            cacheWrite: .reported(0),
            output: .reported(1),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(16),
            sourcePath: "/tmp/x.db",
            recordType: "step-primary",
            parserVersion: "test",
            coverage: .complete
        )
        try store.upsert(records: [record])
        try store.upsert(records: [record])
        XCTAssertEqual(try store.recordCount(), 1)
        let snapshot = Aggregation.snapshot(records: try store.records(), diagnostics: [], reconciliation: [], timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(snapshot.allTime.derivedTotal.knownSum, 16)
    }

    func testTimeBucketsUseLocalTimezoneAndSkipUndatedFromDaily() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        let dated = UsageRecord(
            id: "1",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "r1",
            timestamp: Date(timeIntervalSince1970: 1_767_052_800),
            timezone: calendar.timeZone.identifier,
            model: "m",
            input: .reported(1),
            cachedInput: .reported(0),
            cacheWrite: .reported(0),
            output: .reported(1),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(2),
            sourcePath: "x",
            recordType: "t",
            parserVersion: "t",
            coverage: .complete
        )
        var undated = dated
        undated.id = "2"
        undated.requestId = "r2"
        undated.timestamp = nil
        let snapshot = Aggregation.snapshot(records: [dated, undated], diagnostics: [], reconciliation: [], now: dated.timestamp!, timeZone: calendar.timeZone)
        XCTAssertEqual(snapshot.allTime.records, 2)
        XCTAssertEqual(snapshot.undatedCount, 1)
        XCTAssertEqual(snapshot.daily.count, 1)
        XCTAssertEqual(snapshot.daily[0].records, 1)
    }

    func testCrossProviderTotalsAreMixedAndCacheHitHidden() {
        let agy = UsageRecord(
            id: "a",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "r",
            timestamp: Date(),
            timezone: "UTC",
            model: "g",
            input: .reported(10),
            cachedInput: .reported(90),
            cacheWrite: .reported(0),
            output: .reported(5),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(105),
            sourcePath: "a",
            recordType: "t",
            parserVersion: "t",
            coverage: .complete
        )
        var cursor = agy
        cursor.id = "c"
        cursor.provider = "cursor"
        cursor.tool = "cursor"
        cursor.cachedInput = .unknown
        cursor.derivedTotal = .derived(15)
        let snapshot = Aggregation.snapshot(records: [agy, cursor], diagnostics: [], reconciliation: [])
        XCTAssertTrue(snapshot.mixedLedger)
        XCTAssertNil(snapshot.cacheHitRatio)
        XCTAssertEqual(snapshot.byProvider.count, 2)
    }

    func testCodexSumsIncrementalUsageAndIgnoresCumulativeThreadTotals() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let sessions = home.appendingPathComponent("sessions/2026/12/30")
        let file = sessions.appendingPathComponent("rollout-a.jsonl")
        try FixtureSupport.writeCodexRollout(
            file: file,
            records: [
                FixtureSupport.codexUsageRecord(threadId: "t1", responseId: "r1", timestamp: "2026-12-30T01:00:00.000Z", input: 100, cached: 80, output: 10, reasoning: 4, threadTotal: 110),
                FixtureSupport.codexUsageRecord(threadId: "t1", responseId: "r2", timestamp: "2026-12-30T01:01:00.000Z", input: 50, cached: 40, output: 5, reasoning: 1, threadTotal: 165),
                FixtureSupport.codexUsageRecord(threadId: "t1", responseId: "r1", timestamp: "2026-12-30T01:00:00.000Z", input: 100, cached: 80, output: 10, reasoning: 4, threadTotal: 110)
            ]
        )
        let result = CodexAdapter.scan(codexHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 2)
        XCTAssertEqual(result.records.compactMap(\.derivedTotal.value).reduce(0, +), 165)
        XCTAssertEqual(result.records.compactMap(\.input.value).reduce(0, +), 150)
        XCTAssertEqual(result.records.compactMap(\.cachedInput.value).reduce(0, +), 120)
        XCTAssertTrue(result.records.allSatisfy { $0.derivedTotal == Inclusion.codexDerivedTotal(input: $0.input, output: $0.output) })
        XCTAssertNotEqual(result.records.compactMap(\.derivedTotal.value).reduce(0, +), 110 + 165)
        XCTAssertEqual(Inclusion.codexCacheHitRatio(input: .reported(150), cachedInput: .reported(120)), 0.8)
    }

    func testCodexDuplicateLastTokenUsageWithUnchangedTotalDoesNotIncreaseTotal() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("sessions/rollout-dup.jsonl")
        try FixtureSupport.writeCodexRollout(
            file: file,
            records: [
                FixtureSupport.codexUsageRecord(threadId: "t-dup", responseId: "r-dup", timestamp: "2026-12-30T01:00:00Z", input: 100, cached: 80, output: 20, reasoning: 0, threadTotal: 120),
                FixtureSupport.codexTokenCountEvent(timestamp: "2026-12-30T01:00:01Z", lastTotal: 120, cumulativeTotal: 120, input: 100, cached: 80, output: 20),
                FixtureSupport.codexTokenCountEvent(timestamp: "2026-12-30T01:00:02Z", lastTotal: 120, cumulativeTotal: 120, input: 100, cached: 80, output: 20)
            ]
        )
        let result = CodexAdapter.scan(codexHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records.compactMap(\.derivedTotal.value).reduce(0, +), 120)
    }

    func testCodexReadsCompressedRolloutAndSubagentParent() throws {
        let home = try FixtureSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let plain = home.appendingPathComponent("plain.jsonl")
        try FixtureSupport.writeCodexRollout(
            file: plain,
            records: [
                FixtureSupport.codexUsageRecord(threadId: "child", responseId: "c1", timestamp: "2026-12-30T02:00:00Z", input: 20, cached: 10, output: 2, reasoning: 1, threadTotal: 22)
            ]
        )
        let zst = home.appendingPathComponent("archived_sessions/rollout-child.jsonl.zst")
        try FileManager.default.createDirectory(at: zst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FixtureSupport.compressZstd(source: plain, destination: zst)
        try FixtureSupport.writeCodexState(
            db: home.appendingPathComponent("state_5.sqlite"),
            threads: [
                ("parent", "gpt-test", "user", nil),
                ("child", "gpt-test", "subagent", "parent")
            ],
            edges: [("parent", "child")]
        )
        let result = CodexAdapter.scan(codexHome: home, timezone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records[0].parentId, "parent")
        XCTAssertEqual(result.records[0].subagentId, "child")
        XCTAssertEqual(result.records[0].derivedTotal, .derived(22))
        XCTAssertEqual(result.records[0].recordType, "token_usage_record-zst")
    }

    func testAntigravityProviderCoverageFollowsIncompleteSessions() {
        let record = UsageRecord(
            id: "a",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "r",
            timestamp: Date(),
            timezone: "UTC",
            model: "g",
            input: .reported(10),
            cachedInput: .reported(0),
            cacheWrite: .reported(0),
            output: .reported(5),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(15),
            sourcePath: "a",
            recordType: "t",
            parserVersion: "t",
            coverage: .complete
        )
        let diagnostic = SourceDiagnostic(
            id: "antigravity-desktop",
            tool: "antigravity-desktop",
            status: .partial,
            path: "/tmp",
            summary: "107 sessions, 40 incomplete, 0 parse errors",
            evidence: "generations with no token fields"
        )
        let snapshot = Aggregation.snapshot(records: [record], diagnostics: [diagnostic], reconciliation: [])
        XCTAssertEqual(snapshot.byProvider.first?.coverage, .partial)
        XCTAssertEqual(snapshot.allTime.coverage, .partial)
        XCTAssertEqual(snapshot.today.coverage, .partial)
    }

    func testDiscoveredSourcesStayDistinctFromUnavailableAndKeepKnownSubtotals() {
        let agy = UsageRecord(
            id: "a",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "r",
            timestamp: Date(),
            timezone: "UTC",
            model: "g",
            input: .reported(10),
            cachedInput: .reported(90),
            cacheWrite: .reported(0),
            output: .reported(5),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(105),
            sourcePath: "a",
            recordType: "t",
            parserVersion: "t",
            coverage: .complete
        )
        var cursor = agy
        cursor.id = "c"
        cursor.provider = "cursor"
        cursor.tool = "cursor"
        cursor.cachedInput = .unknown
        cursor.derivedTotal = .derived(15)
        cursor.coverage = .partial
        let diagnostics = [
            SourceDiagnostic(id: "claude-code", tool: "claude-code", status: .discovered, path: "/tmp/.claude", summary: "Discovered, not ingested", evidence: "present"),
            SourceDiagnostic(id: "grok-build", tool: "grok-build", status: .unavailable, path: "/tmp/.grok", summary: "Unavailable", evidence: "no numeric usage")
        ]
        let snapshot = Aggregation.snapshot(records: [agy, cursor], diagnostics: diagnostics, reconciliation: [])
        XCTAssertEqual(snapshot.allTime.cachedInput.field.value, 90)
        XCTAssertTrue(snapshot.allTime.cachedInput.isPartial)
        XCTAssertEqual(Set(snapshot.uncoveredTools), Set(["claude-code", "grok-build"]))
        XCTAssertTrue(snapshot.coverageNote.contains("ingested sources only"))
        XCTAssertEqual(snapshot.allTime.coverage, .partial)
    }

    func testReconciliationDelta() {
        let record = UsageRecord(
            id: "a",
            provider: "google",
            tool: "antigravity",
            sessionId: "s",
            requestId: "r",
            timestamp: ISO8601DateFormatter().date(from: "2026-01-15T12:00:00Z"),
            timezone: "UTC",
            model: "g",
            input: .reported(10),
            cachedInput: .reported(0),
            cacheWrite: .reported(0),
            output: .reported(5),
            reasoning: .unknown,
            reportedTotal: .unknown,
            derivedTotal: .derived(15),
            sourcePath: "a",
            recordType: "t",
            parserVersion: "t",
            coverage: .complete
        )
        let entry = ReconciliationEntry(provider: "antigravity", periodStart: "2026-01-01", periodEnd: "2026-01-31", officialTotal: 20)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let delta = Reconciliation.deltas(entries: [entry], records: [record], calendar: calendar)[0]
        XCTAssertEqual(delta.totalDelta, 5)
    }
}
