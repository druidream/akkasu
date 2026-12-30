import SwiftUI
import Charts
import AkkasuCore

struct MainWindow: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedTab: String? = "Overview"

    var body: some View {
        NavigationSplitView {
            List(["Overview", "Timeline", "Providers", "Reconciliation", "Diagnostics"], id: \.self, selection: $selectedTab) { item in
                Text(item)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            Group {
                switch selectedTab ?? "Overview" {
                case "Timeline": timeline
                case "Providers": providers
                case "Reconciliation": reconciliation
                case "Diagnostics": diagnostics
                default: overview
                }
            }
            .padding(20)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(model.scanning ? "Scanning…" : "Scan") { model.scan() }
                        .disabled(model.scanning)
                }
            }
        }
        .navigationTitle("Akkasu")
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Local usage ledger")
                    .font(.largeTitle)
                Text(model.status)
                    .foregroundStyle(.secondary)
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red)
                }
                if let snapshot = model.snapshot {
                    if snapshot.mixedLedger {
                        Text("Cross-provider totals are a mixed ledger, not a comparable compute or cost figure.")
                            .foregroundStyle(.secondary)
                    }
                    Text(snapshot.coverageNote)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        statCard("All time", snapshot.allTime)
                        statCard("Today", snapshot.today)
                        peakCard(snapshot.peakDay)
                    }
                    composition(snapshot.allTime)
                    if let ratio = snapshot.cacheHitRatio {
                        Text("Cache hit ratio: \(String(format: "%.2f%%", ratio * 100))")
                    } else {
                        Text("Cache hit ratio: hidden unless cached input is reported for the current slice.")
                            .foregroundStyle(.secondary)
                    }
                    Text("Coverage: \(snapshot.allTime.coverage.rawValue). Today: \(snapshot.today.coverage.rawValue). Undated records: \(snapshot.undatedCount). Timezone: \(snapshot.timezone).")
                        .foregroundStyle(.secondary)
                    Text("Display uses M/B by default. Exact values are shown beside each total.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Unknown")
                }
            }
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Timeline").font(.largeTitle)
            if let snapshot = model.snapshot {
                Chart(snapshot.daily) { day in
                    BarMark(
                        x: .value("Day", day.label),
                        y: .value("Tokens", day.derivedTotal.knownSum)
                    )
                }
                .frame(height: 240)
                Table(snapshot.monthly) {
                    TableColumn("Month", value: \.label)
                    TableColumn("Records") { row in Text("\(row.records)") }
                    TableColumn("Total") { row in Text(TokenFormat.compact(row.derivedTotal.field)) }
                    TableColumn("Exact") { row in Text(row.derivedTotal.field.display) }
                }
                Table(Array(snapshot.daily.suffix(31).reversed())) {
                    TableColumn("Day", value: \.label)
                    TableColumn("Records") { row in Text("\(row.records)") }
                    TableColumn("Total") { row in Text(TokenFormat.compact(row.derivedTotal.field)) }
                    TableColumn("Exact") { row in Text(row.derivedTotal.field.display) }
                }
            } else {
                Text("Unknown")
            }
        }
    }

    private var providers: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Providers and models").font(.largeTitle)
            if let snapshot = model.snapshot {
                Table(snapshot.byProvider) {
                    TableColumn("Provider", value: \.label)
                    TableColumn("Coverage") { row in Text(row.coverage.rawValue) }
                    TableColumn("Input") { row in Text(TokenFormat.compact(row.input.field)) }
                    TableColumn("Cached") { row in Text(TokenFormat.compact(row.cachedInput.field)) }
                    TableColumn("Output") { row in Text(TokenFormat.compact(row.output.field)) }
                    TableColumn("Total") { row in Text(TokenFormat.compact(row.derivedTotal.field)) }
                }
                Table(snapshot.byModel) {
                    TableColumn("Model", value: \.label)
                    TableColumn("Records") { row in Text("\(row.records)") }
                    TableColumn("Total") { row in Text(TokenFormat.compact(row.derivedTotal.field)) }
                    TableColumn("Exact") { row in Text(row.derivedTotal.field.display) }
                }
            }
        }
    }

    private var reconciliation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reconciliation").font(.largeTitle)
            Text("Official server usage files were not found locally. Enter official figures manually. Cursor costInCents is not official billing.")
                .foregroundStyle(.secondary)
            Form {
                TextField("Provider", text: $model.officialProvider)
                TextField("Period start YYYY-MM-DD", text: $model.officialStart)
                TextField("Period end YYYY-MM-DD", text: $model.officialEnd)
                TextField("Official total tokens", text: $model.officialTotal)
                TextField("Note", text: $model.officialNote)
                Button("Save official figure") { model.saveReconciliation() }
            }
            .frame(maxWidth: 480)
            if let snapshot = model.snapshot {
                Table(snapshot.reconciliation) {
                    TableColumn("Provider") { row in Text(row.entry.provider) }
                    TableColumn("Period") { row in Text("\(row.entry.periodStart) → \(row.entry.periodEnd)") }
                    TableColumn("Akkasu") { row in Text(row.akkasuTotal.display) }
                    TableColumn("Official") { row in Text(row.entry.officialTotal.map(TokenFormat.exact) ?? "Unknown") }
                    TableColumn("Delta") { row in Text(row.totalDelta.map(TokenFormat.exact) ?? "Unknown") }
                }
            }
        }
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Source diagnostics").font(.largeTitle)
            Text("Unavailable means usage cannot be read. Discovered means the source is present and not ingested. Known subtotals stay visible when coverage is partial.")
                .foregroundStyle(.secondary)
            if let snapshot = model.snapshot {
                Table(snapshot.diagnostics) {
                    TableColumn("Tool", value: \.tool)
                    TableColumn("Status") { row in Text(row.status.rawValue) }
                    TableColumn("Summary", value: \.summary)
                    TableColumn("Evidence", value: \.evidence)
                }
            }
        }
    }

    private func statCard(_ title: String, _ slice: UsageSlice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(slice.records == 0 ? "Unknown" : TokenFormat.compact(slice.derivedTotal.field))
                .font(.title)
            Text(slice.records == 0 ? "No dated rows" : slice.derivedTotal.field.display)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(slice.records) records · \(slice.coverage.rawValue)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private func peakCard(_ slice: UsageSlice?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Peak day").font(.headline)
            Text(slice?.label ?? "Unknown")
                .font(.title)
            Text(slice.map { TokenFormat.compact($0.derivedTotal.field) } ?? "Unknown")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private func composition(_ slice: UsageSlice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Token composition").font(.headline)
            labeled("Input", slice.input.field)
            labeled("Cached input", slice.cachedInput.field, partial: slice.cachedInput.isPartial)
            labeled("Cache write", slice.cacheWrite.field, partial: slice.cacheWrite.isPartial)
            labeled("Output", slice.output.field)
            labeled("Reasoning", slice.reasoning.field, partial: slice.reasoning.isPartial)
            labeled("Derived total", slice.derivedTotal.field)
        }
    }

    private func labeled(_ title: String, _ field: TokenField, partial: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(TokenFormat.compact(field))
            Text(partial ? "\(field.display) · partial" : field.display)
                .foregroundStyle(.secondary)
                .frame(width: 200, alignment: .trailing)
        }
        .font(.body.monospacedDigit())
    }
}
