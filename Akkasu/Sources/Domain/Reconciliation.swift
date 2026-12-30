import Foundation

public enum Reconciliation {
    public static func deltas(
        entries: [ReconciliationEntry],
        records: [UsageRecord],
        calendar: Calendar
    ) -> [ReconciliationDelta] {
        entries.map { entry in
            let matched = records.filter { record in
                providerMatches(record: record, provider: entry.provider)
                    && inPeriod(record: record, start: entry.periodStart, end: entry.periodEnd, calendar: calendar)
            }
            var slice = UsageSlice(id: entry.id, label: entry.provider)
            for record in matched {
                slice.add(record)
            }
            let input = slice.input.displayUnknownIfIncomplete
            let cached = slice.cachedInput.displayUnknownIfIncomplete
            let output = slice.output.displayUnknownIfIncomplete
            let total = slice.derivedTotal.displayUnknownIfIncomplete
            return ReconciliationDelta(
                entry: entry,
                akkasuInput: input,
                akkasuCachedInput: cached,
                akkasuOutput: output,
                akkasuTotal: total,
                inputDelta: delta(official: entry.officialInput, akkasu: input),
                cachedInputDelta: delta(official: entry.officialCachedInput, akkasu: cached),
                outputDelta: delta(official: entry.officialOutput, akkasu: output),
                totalDelta: delta(official: entry.officialTotal, akkasu: total)
            )
        }
    }

    public static func providerMatches(record: UsageRecord, provider: String) -> Bool {
        let needle = provider.lowercased()
        return record.provider.lowercased() == needle
            || record.tool.lowercased() == needle
    }

    public static func inPeriod(record: UsageRecord, start: String, end: String, calendar: Calendar) -> Bool {
        guard let timestamp = record.timestamp else { return false }
        let day = Aggregation.dayKey(timestamp, calendar: calendar)
        return day >= start && day <= end
    }

    private static func delta(official: Int64?, akkasu: TokenField) -> Int64? {
        guard let official, let value = akkasu.value, akkasu.kind != .unknown else {
            return nil
        }
        return official - value
    }
}
