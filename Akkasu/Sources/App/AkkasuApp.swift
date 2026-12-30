import SwiftUI
import AkkasuCore

@main
struct AkkasuApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Akkasu") {
            MainWindow()
                .environmentObject(model)
                .frame(minWidth: 920, minHeight: 640)
        }
        .defaultSize(width: 1080, height: 760)

        MenuBarExtra("Akkasu", systemImage: "chart.bar.doc.horizontal") {
            MenuBarView()
                .environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var snapshot: ObservatorySnapshot?
    @Published var status: String = "Idle"
    @Published var scanning = false
    @Published var errorMessage: String?
    @Published var officialProvider = "antigravity"
    @Published var officialStart = ""
    @Published var officialEnd = ""
    @Published var officialTotal = ""
    @Published var officialNote = ""

    private var store: LedgerStore?

    init() {
        do {
            store = try LedgerStore()
            snapshot = try ScanService.load(store: store!)
            if snapshot?.allTime.records == 0 {
                status = "No ledger yet. Scan local sources."
            } else {
                status = "Loaded ledger"
            }
        } catch {
            errorMessage = String(describing: error)
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        officialStart = String(today.prefix(8)) + "01"
        officialEnd = today
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        status = "Scanning local sources…"
        errorMessage = nil
        Task.detached {
            do {
                let store = try LedgerStore()
                let report = try ScanService.scan(store: store)
                await MainActor.run {
                    self.store = store
                    self.snapshot = report.snapshot
                    self.status = "Scan complete. Ledger rows: \(report.ledgerCount)"
                    self.scanning = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = String(describing: error)
                    self.status = "Scan failed"
                    self.scanning = false
                }
            }
        }
    }

    func saveReconciliation() {
        guard let store else { return }
        let total = Int64(officialTotal.replacingOccurrences(of: ",", with: ""))
        let entry = ReconciliationEntry(
            provider: officialProvider,
            periodStart: officialStart,
            periodEnd: officialEnd,
            officialTotal: total,
            note: officialNote
        )
        do {
            try store.saveReconciliation(entry)
            snapshot = try ScanService.load(store: store)
            status = "Saved reconciliation entry"
        } catch {
            errorMessage = String(describing: error)
        }
    }
}
