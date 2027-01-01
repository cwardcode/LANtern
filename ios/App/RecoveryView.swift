import LANternKit
import SwiftUI

struct RecoveryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let record: PrintRecord

    var guidance: PrintRecovery {
        PrintRecovery.guidance(record, status: store.status, connected: store.connected,
                               fresh: store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true)
    }

    var body: some View {
        List {
            Section(record.title) {
                LabeledContent("Last recorded state", value: record.stateLabel)
                Text(guidance.confirmed)
                Text(guidance.unknown).foregroundStyle(.orange)
                if let note = record.recoveryNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("What to check") {
                ForEach(guidance.steps, id: \.self) { Text($0) }
                if guidance.canReviewResume {
                    Text("The Printer tab’s Resume button remains a separate, deliberate action.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("No automatic recovery") {
                Text("LANtern does not resume, restart, heat, or move the printer from this screen.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Check printer connection") { store.connect() }.accessibilityHint("Reconnects telemetry; does not resume printing")
            }
        }
        .navigationTitle(guidance.title)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
    }
}
