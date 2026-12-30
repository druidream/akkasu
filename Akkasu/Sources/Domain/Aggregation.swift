import Foundation

public struct FieldAggregate: Sendable, Equatable {
    public var knownSum: Int64
    public var knownCount: Int
    public var unknownCount: Int

    public init(knownSum: Int64 = 0, knownCount: Int = 0, unknownCount: Int = 0) {
        self.knownSum = knownSum
        self.knownCount = knownCount
        self.unknownCount = unknownCount
    }

    public mutating func add(_ field: TokenField) {
        if let value = field.value, field.kind != .unknown {
            knownSum += value
            knownCount += 1
        } else {
            unknownCount += 1
        }
    }

    public var field: TokenField {
        if knownCount == 0 {
            return .unknown
        }
        if unknownCount > 0 {
            return TokenField(value: knownSum, kind: .derived)
        }
        return TokenField(value: knownSum, kind: .reported)
    }

    public var isPartial: Bool {
        unknownCount > 0 && knownCount > 0
    }

    public var displayUnknownIfIncomplete: TokenField {
        if unknownCount > 0 {
            return .unknown
        }
        return field
    }
}

public struct UsageSlice: Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var records: Int
    public var input: FieldAggregate
    public var cachedInput: FieldAggregate
    public var cacheWrite: FieldAggregate
    public var output: FieldAggregate
    public var reasoning: FieldAggregate
    public var derivedTotal: FieldAggregate
    public var coverage: Coverage

    public init(id: String, label: String) {
        self.id = id
        self.label = label
        self.records = 0
        self.input = FieldAggregate()
        self.cachedInput = FieldAggregate()
        self.cacheWrite = FieldAggregate()
        self.output = FieldAggregate()
        self.reasoning = FieldAggregate()
        self.derivedTotal = FieldAggregate()
        self.coverage = .unavailable
    }

    public mutating func add(_ record: UsageRecord) {
        records += 1
        input.add(record.input)
        cachedInput.add(record.cachedInput)
        cacheWrite.add(record.cacheWrite)
        output.add(record.output)
        reasoning.add(record.reasoning)
        derivedTotal.add(record.derivedTotal)
        coverage = Self.merge(coverage, record.coverage)
    }

    public var cacheHitRatio: Double? {
        guard cachedInput.unknownCount == 0 else { return nil }
        if id == "codex" || label.hasPrefix("codex") {
            return Inclusion.codexCacheHitRatio(input: input.field, cachedInput: cachedInput.field)
        }
        if id.hasPrefix("antigravity") || label.hasPrefix("antigravity") {
            return Inclusion.cacheHitRatio(input: input.field, cachedInput: cachedInput.field)
        }
        return nil
    }

    public var hasKnownSubtotal: Bool {
        derivedTotal.knownCount > 0
    }

    public var mixedLedger: Bool {
        false
    }

    static func merge(_ current: Coverage, _ next: Coverage) -> Coverage {
        if current == .unavailable { return next }
        if current == .complete && next == .complete { return .complete }
        return .partial
    }
}

public struct ObservatorySnapshot: Sendable {
    public var generatedAt: Date
    public var timezone: String
    public var allTime: UsageSlice
    public var today: UsageSlice
    public var monthly: [UsageSlice]
    public var daily: [UsageSlice]
    public var byProvider: [UsageSlice]
    public var byModel: [UsageSlice]
    public var peakDay: UsageSlice?
    public var undatedCount: Int
    public var mixedLedger: Bool
    public var cacheHitRatio: Double?
    public var diagnostics: [SourceDiagnostic]
    public var reconciliation: [ReconciliationDelta]
    public var ingestedTools: [String]
    public var uncoveredTools: [String]
    public var coverageNote: String
}

public enum Aggregation {
    public static func snapshot(
        records: [UsageRecord],
        diagnostics: [SourceDiagnostic],
        reconciliation: [ReconciliationEntry],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> ObservatorySnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let tzid = timeZone.identifier
        let todayKey = dayKey(now, calendar: calendar)

        var allTime = UsageSlice(id: "all", label: "All time")
        var today = UsageSlice(id: todayKey, label: todayKey)
        var monthly: [String: UsageSlice] = [:]
        var daily: [String: UsageSlice] = [:]
        var byProvider: [String: UsageSlice] = [:]
        var byModel: [String: UsageSlice] = [:]
        var undated = 0
        var tools = Set<String>()

        for record in records {
            allTime.add(record)
            tools.insert(record.tool)

            var provider = byProvider[record.tool] ?? UsageSlice(id: record.tool, label: record.tool)
            provider.add(record)
            byProvider[record.tool] = provider

            let modelKey = "\(record.tool):\(record.model)"
            var model = byModel[modelKey] ?? UsageSlice(id: modelKey, label: "\(record.tool) / \(record.model)")
            model.add(record)
            byModel[modelKey] = model

            guard let timestamp = record.timestamp else {
                undated += 1
                continue
            }
            let day = dayKey(timestamp, calendar: calendar)
            let month = String(day.prefix(7))
            var daySlice = daily[day] ?? UsageSlice(id: day, label: day)
            daySlice.add(record)
            daily[day] = daySlice
            var monthSlice = monthly[month] ?? UsageSlice(id: month, label: month)
            monthSlice.add(record)
            monthly[month] = monthSlice
            if day == todayKey {
                today.add(record)
            }
        }

        applyProviderCoverage(&byProvider, diagnostics: diagnostics)

        let ingested = tools.sorted()
        let uncovered = uncoveredTools(from: diagnostics, ingested: tools)
        let observatoryPartial = !uncovered.isEmpty || diagnostics.contains { $0.status != .complete }

        if allTime.records > 0 && observatoryPartial {
            allTime.coverage = .partial
        }
        if today.records == 0 {
            today.coverage = .unavailable
        } else if observatoryPartial {
            today.coverage = .partial
        }

        let dailySorted = daily.values.sorted { $0.id < $1.id }
        let peak = dailySorted.max { lhs, rhs in
            (lhs.derivedTotal.knownSum, lhs.id) < (rhs.derivedTotal.knownSum, rhs.id)
        }

        let mixed = tools.count > 1
        let cacheHit: Double? = {
            if mixed { return nil }
            guard allTime.cachedInput.unknownCount == 0 else { return nil }
            if tools == ["codex"] {
                return Inclusion.codexCacheHitRatio(input: allTime.input.field, cachedInput: allTime.cachedInput.field)
            }
            if !tools.isEmpty && tools.allSatisfy({ $0.hasPrefix("antigravity") }) {
                return Inclusion.cacheHitRatio(input: allTime.input.field, cachedInput: allTime.cachedInput.field)
            }
            return nil
        }()

        let coverageNote: String
        if ingested.isEmpty {
            coverageNote = "No ingested usage. Uncovered tools are not counted as zero."
        } else if uncovered.isEmpty && !observatoryPartial {
            coverageNote = "Totals include ingested sources only."
        } else {
            coverageNote = "Totals include ingested sources only: \(ingested.joined(separator: ", ")). Uncovered or incomplete sources are not counted as zero."
        }

        let deltas = Reconciliation.deltas(
            entries: reconciliation,
            records: records,
            calendar: calendar
        )

        return ObservatorySnapshot(
            generatedAt: now,
            timezone: tzid,
            allTime: allTime,
            today: today,
            monthly: monthly.values.sorted { $0.id < $1.id },
            daily: dailySorted,
            byProvider: byProvider.values.sorted { $0.id < $1.id },
            byModel: byModel.values.sorted { $0.derivedTotal.knownSum > $1.derivedTotal.knownSum },
            peakDay: peak,
            undatedCount: undated,
            mixedLedger: mixed,
            cacheHitRatio: cacheHit,
            diagnostics: diagnostics,
            reconciliation: deltas,
            ingestedTools: ingested,
            uncoveredTools: uncovered,
            coverageNote: coverageNote
        )
    }

    private static func applyProviderCoverage(_ byProvider: inout [String: UsageSlice], diagnostics: [SourceDiagnostic]) {
        for (tool, slice) in byProvider {
            let related = diagnostics.filter { diagnostic in
                family(diagnostic.tool) == family(tool)
            }
            let present = related.filter { $0.status != .unavailable }
            guard !present.isEmpty else { continue }
            let status: SourceStatus = present.contains(where: { $0.status != .complete }) ? .partial : .complete
            var updated = slice
            updated.coverage = UsageSlice.merge(slice.coverage, status.coverage)
            byProvider[tool] = updated
        }
    }

    private static func uncoveredTools(from diagnostics: [SourceDiagnostic], ingested: Set<String>) -> [String] {
        var tools: [String] = []
        for diagnostic in diagnostics {
            let familyName = family(diagnostic.tool)
            if ingested.contains(where: { family($0) == familyName }) { continue }
            if diagnostic.status == .unavailable && diagnostic.summary == "Unavailable" && diagnostic.evidence.contains("missing") {
                tools.append(diagnostic.tool)
                continue
            }
            if diagnostic.status != .complete {
                tools.append(diagnostic.tool)
            }
        }
        return Array(Set(tools)).sorted()
    }

    private static func family(_ tool: String) -> String {
        if tool.hasPrefix("antigravity") { return "antigravity" }
        return tool
    }

    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}
