import AppKit
import SwiftUI
import AkkasuCore

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Akkasu")
                .font(.headline)
            Text("Local AI usage ledger")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let snapshot = model.snapshot {
                metric("Today", snapshot.today.derivedTotal.field, unknownIfEmpty: snapshot.today.records == 0)
                metric("All time", snapshot.allTime.derivedTotal.field, unknownIfEmpty: snapshot.allTime.records == 0)
                if snapshot.mixedLedger {
                    Text("Mixed ledger: provider totals are not comparable compute or cost.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(snapshot.coverageNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(snapshot.byProvider) { provider in
                    HStack {
                        Text(provider.label)
                        Spacer()
                        Text(TokenFormat.compact(provider.derivedTotal.field))
                            .monospacedDigit()
                    }
                    .font(.caption)
                }
            } else {
                Text("Unknown")
                    .foregroundStyle(.secondary)
            }

            Divider()
            Text(model.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let error = model.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
            HStack {
                Button(model.scanning ? "Scanning…" : "Scan") {
                    model.scan()
                }
                .disabled(model.scanning)
                Button("Open Akkasu") {
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.title == "Akkasu" || $0.isVisible }) {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 320)
    }

    private func metric(_ title: String, _ field: TokenField, unknownIfEmpty: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(unknownIfEmpty ? "Unknown" : TokenFormat.compact(field))
                .font(.title3.monospacedDigit())
        }
    }
}
