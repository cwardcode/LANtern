import LANternKit
import SwiftUI

struct PreflightView: View {
    @EnvironmentObject var store: AppStore
    let usage: [FilamentUse]
    let mapping: [Int]
    let printer: String
    var plate = 1
    var selectedPlate = ""
    var slicedPlate: String? = nil
    var nozzle: String? = nil
    var outside = false
    var file = ""

    var checks: [PreflightCheck] {
        PreflightCheck.checks(status: store.status, connected: store.connected,
                              fresh: store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true,
                              plate: plate, selectedPlate: selectedPlate, slicedPlate: slicedPlate, nozzle: nozzle, outside: outside,
                              usage: usage, mapping: mapping, inventory: store.scopedInventory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preflight · \(printer)").font(.subheadline.weight(.semibold))
            if !file.isEmpty {
                let summary = PreflightCheck.summary(printer: printer, file: file, plate: plate, material: usage.map(\.type).joined(separator: ", "),
                                                     nozzle: nozzle ?? "", checks: checks)
                Text(checks.contains(where: \.blocking) ? "Not ready to print" : "Ready to print").font(.headline)
                ForEach(summary, id: \.self) { Text($0).font(.caption) }
            }
            ForEach(checks) { check in
                Label("\(check.title): \(check.detail)", systemImage: check.blocking ? "xmark.octagon" : "checkmark.circle")
                    .font(.caption).foregroundStyle(check.blocking ? .red : .secondary)
            }
            ForEach(Array(usage.enumerated()), id: \.offset) { i, use in
                let slot = mapping.indices.contains(i) ? mapping[i] : PrinterCommand.externalSpool
                let spool = store.scopedInventory.spool(inSlot: slot)
                let tray = store.status.ams.flatMap(\.trays).first { $0.id == slot }
                let name = spool?.name ?? tray?.type ?? (slot == PrinterCommand.externalSpool ? "External spool" : "Not selected")
                let remaining = spool.map { $0.remainingGrams - use.usedG }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(use.type) → \(name)").font(.caption.weight(.semibold))
                    Text(remaining.map { $0 < 0 ? "\(Int(ceil(-$0))) g short · estimate" : "After print: \(Int($0)) g estimated" } ?? "Remaining grams unknown")
                        .font(.caption).foregroundStyle(remaining.map { $0 <= 0 } == true ? .orange : .secondary)
                }
            }
            if MappingSafety.blocking(MappingSafety.issues(usage, mapping: mapping, status: store.status)) {
                Label("Resolve filament blockers before starting.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
            }
        }
    }
}
