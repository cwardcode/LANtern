import LANternKit
import SwiftUI

struct ReplacementSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let replacement: SpoolReplacement

    var body: some View {
        NavigationStack {
            Form {
                Text("The filament in this slot changed. Was it a replacement, or a correction to the same spool?")
                if let old = store.inventory.spools.first(where: { $0.id == replacement.old }) { Text("Previous: \(old.name) · \(old.material)") }
                if let new = store.inventory.spools.first(where: { $0.id == replacement.new }) { Text("Detected: \(new.name) · \(new.material)") }
                Text(store.inventory.mergePreview(replacement.new, into: replacement.old)).font(.caption).foregroundStyle(.secondary)
                Button("New spool — keep both records") { store.inventory.resolve(replacement, correction: false); dismiss() }
                Button("Correction — keep previous history") {
                    for i in store.library.history.indices {
                        store.library.history[i].spoolIDs = store.library.history[i].spoolIDs.map { $0 == replacement.new ? replacement.old : $0 }
                    }
                    store.inventory.resolve(replacement, correction: true); dismiss()
                }
            }.navigationTitle("Filament changed")
        }
    }
}

struct SpoolDetails: View {
    @EnvironmentObject var store: AppStore
    let spool: Spool
    var current: Spool { store.inventory.spools.first(where: { $0.id == spool.id }) ?? spool }
    var records: [PrintRecord] { store.library.history.filter { $0.spoolIDs.contains(spool.id) } }

    var body: some View {
        List {
            Section("Spool") {
                LabeledContent("Material", value: current.material)
                LabeledContent("Remaining", value: "\(Int(current.remainingGrams)) / \(Int(current.totalGrams)) g")
                LabeledContent("Weight confidence", value: current.weightConfidence)
                LabeledContent("Identity", value: !current.tagUID.isEmpty ? "RFID tag" : !current.trayUUID.isEmpty ? "AMS tray UUID" : "Material and colour only")
                if current.slot != nil && current.weightSource.isEmpty { Text("No reliable remaining-weight source; verify before relying on it.").font(.caption).foregroundStyle(.orange) }
                if let updated = current.weightUpdated { LabeledContent("Weight updated", value: updated.formatted()) }
                if let seen = current.lastSeen { LabeledContent("Last seen", value: seen.formatted(date: .abbreviated, time: .shortened)) }
                if !current.vendor.isEmpty { LabeledContent("Vendor", value: current.vendor) }
                if let price = current.price { LabeledContent("Purchase price", value: price.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))) }
                if current.reorderThreshold > 0 && current.remainingGrams <= current.reorderThreshold {
                    Label("Reorder soon · \(current.vendor.isEmpty ? current.name : current.vendor)", systemImage: "cart").foregroundStyle(.orange)
                }
                if let purchase = current.purchased { LabeledContent("Purchased", value: purchase.formatted(date: .abbreviated, time: .omitted)) }
                if !current.profile.isEmpty { LabeledContent("Profile", value: current.profile) }
                if let k = current.kValue { LabeledContent("K value", value: String(format: "%.3f", k)) }
                Button("Mark empty") { store.markSpoolEmpty(spool.id) }
                Button(current.archived ? "Unarchive spool" : "Archive spool") {
                    if let i = store.inventory.spools.firstIndex(where: { $0.id == spool.id }) { store.inventory.spools[i].archived.toggle() }
                }
            }
            Section("Print usage") {
                if records.isEmpty { Text("No linked prints yet.").foregroundStyle(.secondary) }
                ForEach(records) { record in
                    let grams = record.spoolIDs.firstIndex(of: spool.id).map { record.usage.indices.contains($0) ? record.usage[$0] : 0 } ?? 0
                    VStack(alignment: .leading) {
                        Text(record.title)
                        Text("\(record.stateLabel) · \(grams, specifier: "%.1f") g · \(record.date.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("History") {
                ForEach(store.inventory.events.filter { $0.spool == spool.id }) { event in
                    VStack(alignment: .leading) {
                        Text(event.action)
                        Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle(current.name)
    }
}
