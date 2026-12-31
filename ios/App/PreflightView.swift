import LANternKit
import SwiftUI

struct PreflightView: View {
    @EnvironmentObject var store: AppStore
    let usage: [FilamentUse]
    let mapping: [Int]
    let printer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preflight · \(printer)").font(.subheadline.weight(.semibold))
            ForEach(Array(usage.enumerated()), id: \.offset) { i, use in
                let slot = mapping.indices.contains(i) ? mapping[i] : PrinterCommand.externalSpool
                let spool = store.scopedInventory.spool(inSlot: slot)
                let tray = store.status.ams.flatMap(\.trays).first { $0.id == slot }
                let name = spool?.name ?? tray?.type ?? (slot == PrinterCommand.externalSpool ? "External spool" : "Not selected")
                let remaining = spool.map { max(0, $0.remainingGrams - use.usedG) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(use.type) → \(name)").font(.caption.weight(.semibold))
                    Text(remaining.map { "After print: \(Int($0)) g estimated" } ?? "Remaining grams unknown")
                        .font(.caption).foregroundStyle(remaining.map { $0 <= 0 } == true ? .orange : .secondary)
                }
            }
            if MappingSafety.blocking(MappingSafety.issues(usage, mapping: mapping, status: store.status)) {
                Label("Resolve filament blockers before starting.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
            }
        }
    }
}
