import Foundation
import AkkasuCore

@main
struct AkkasuScanMain {
    static func main() {
        do {
            let store = try LedgerStore()
            let before = try store.recordCount()
            let report = try ScanService.scan(store: store)
            let after = try store.recordCount()
            let snapshot = report.snapshot
            print("Akkasu scan")
            print("ledger_before=\(before) upserted=\(report.recordsUpserted) ledger_after=\(after)")
            print("all_time_records=\(snapshot.allTime.records)")
            print("input=\(snapshot.allTime.input.field.display) cached=\(snapshot.allTime.cachedInput.displayUnknownIfIncomplete.display) output=\(snapshot.allTime.output.field.display) total=\(snapshot.allTime.derivedTotal.field.display)")
            print("mixed_ledger=\(snapshot.mixedLedger) cache_hit=\(snapshot.cacheHitRatio.map { String(format: "%.4f", $0) } ?? "hidden")")
            print("today_records=\(snapshot.today.records) undated=\(snapshot.undatedCount)")
            if let peak = snapshot.peakDay {
                print("peak_day=\(peak.label) total=\(peak.derivedTotal.field.display)")
            }
            for provider in snapshot.byProvider {
                print("provider \(provider.label) records=\(provider.records) input=\(TokenFormat.compact(provider.input.field)) output=\(TokenFormat.compact(provider.output.field)) cached=\(provider.cachedInput.displayUnknownIfIncomplete.display) coverage=\(provider.coverage.rawValue)")
            }
            for diagnostic in snapshot.diagnostics {
                print("diagnostic \(diagnostic.tool) \(diagnostic.status.rawValue) \(diagnostic.summary)")
            }
            if try store.containsConversationText() {
                fputs("ledger contains oversized text fields\n", stderr)
                exit(2)
            }
        } catch {
            fputs("scan failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
