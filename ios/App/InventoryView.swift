import LANternKit
import SwiftUI

/// Tracks spools by weight; assign one to an AMS slot and prints deduct their estimated usage.
struct InventoryCard: View {
    @EnvironmentObject var store: AppStore
    @State private var adding = false
    @State private var editing: Spool?
    @State private var detail: Spool?
    @State private var merge: (UUID, UUID)?

    var slots: [AMSTray] { store.status.ams.flatMap(\.trays).filter(\.supportsLegacyMapping) }

    var body: some View {
        Card(title: "Spool inventory", icon: "scalemass.fill") {
            if store.scopedInventory.spools.isEmpty {
                Text("AMS filaments appear here automatically; you can also add spools manually.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(store.scopedInventory.spools) { sp in
                HStack(spacing: 12) {
                    SpoolView(colorHex: sp.colorHex).frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Button { editing = sp } label: { Text("\(sp.name) · \(sp.material)").font(.subheadline.weight(.semibold)) }.buttonStyle(.plain)
                        ProgressView(value: sp.fraction).tint(sp.remainingGrams <= store.inventory.lowThresholdGrams ? .orange : .accentGreen)
                        Text("\(Int(sp.remainingGrams)) g left").font(.caption).foregroundStyle(.secondary)
                        Text(sp.confidenceShort).font(.caption2).foregroundStyle(.secondary)
                        if sp.autoDetected { Text("Detected by AMS").font(.caption2).foregroundStyle(.secondary) }
                        if let k = sp.kValue { Text("K \(k, specifier: "%.3f")").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Menu {
                        ForEach(slots) { t in
                            Button("AMS \(t.amsId + 1) slot \(t.trayId + 1)") { store.assignSpool(sp.id, slot: t.id) }
                        }
                        Button("Not loaded") { store.assignSpool(sp.id, slot: nil) }
                        Button("Edit spool") { editing = sp }
                        Button("Spool details & history") { detail = sp }
                        Button("Mark empty") { store.markSpoolEmpty(sp.id) }
                        ForEach(store.inventory.duplicates(sp)) { duplicate in
                            Button("Merge into \(duplicate.name)") { merge = (sp.id, duplicate.id) }
                        }
                        Button("Delete", role: .destructive) { store.inventory.spools.removeAll { $0.id == sp.id } }
                    } label: {
                        Text(sp.slot.map { "AMS \($0 / 4 + 1)·\($0 % 4 + 1)" } ?? "Unloaded").font(.caption.weight(.semibold))
                    }
                }
            }
            if store.inventory.spools.contains(where: { $0.archived }) {
                DisclosureGroup("Archived spools") {
                    ForEach(store.inventory.spools.filter(\.archived)) { spool in
                        Button(spool.name) { detail = spool }
                    }
                }
            }
            let reorder = store.scopedInventory.spools.filter { $0.reorderThreshold > 0 && $0.remainingGrams <= $0.reorderThreshold }
            if !reorder.isEmpty {
                Section("Reorder list") {
                    ForEach(reorder) { spool in Text("\(spool.name) · \(spool.vendor.isEmpty ? "set vendor" : spool.vendor)") }
                }
            }
            Button { adding = true } label: { Label("Add spool", systemImage: "plus") }.buttonStyle(.bordered)
        }
        .sheet(isPresented: $adding) { AddSpoolSheet() }
        .sheet(item: $editing) { EditSpoolSheet(spool: $0) }
        .sheet(item: $detail) { spool in NavigationStack { SpoolDetails(spool: spool) } }
        .confirmationDialog("Merge spool records?", isPresented: Binding(get: { merge != nil }, set: { if !$0 { merge = nil } })) {
            Button("Merge") { if let (a,b) = merge { store.mergeSpools(a, into: b); merge = nil } }
        } message: { if let (a,b) = merge { Text(store.inventory.mergePreview(a, into: b)) } }
    }
}

private struct AddSpoolSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var material = "PLA"
    @State private var color = Color.white
    @State private var grams = 1000.0
    @State private var profile = ""
    @State private var vendor = ""
    @State private var price = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Bambu PLA Basic Red)", text: $name)
                Picker("Material", selection: $material) {
                    ForEach(PrintView.materials, id: \.self) { Text($0) }
                }

                ColorPicker("Colour", selection: $color, supportsOpacity: false)
                TextField("Optional Orca filament profile", text: $profile)
                TextField("Vendor", text: $vendor)
                TextField("Purchase price (optional)", text: $price).keyboardType(.decimalPad)
                Stepper("Weight \(Int(grams)) g", value: $grams, in: 100...5000, step: 50)
            }
            .navigationTitle("New spool")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        var spool = Spool(name: name.isEmpty ? material : name, material: material,
                                          colorHex: color.hexString, totalGrams: grams)
                        spool.printerID = store.selectedPrinter
                        spool.profile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
                        spool.vendor = vendor
                        spool.price = Double(price.replacingOccurrences(of: ",", with: "."))
                        spool.purchased = Date()
                        store.inventory.spools.append(spool)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct EditSpoolSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let spool: Spool
    @State private var name = ""
    @State private var profile = ""
    @State private var grams = ""
    @State private var k = ""
    @State private var tag = ""
    @State private var vendor = ""
    @State private var price = ""
    @State private var reorder = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Orca filament profile", text: $profile)
                TextField("Remaining grams", text: $grams).keyboardType(.decimalPad)
                TextField("K value (optional)", text: $k).keyboardType(.decimalPad)
                TextField("RFID tag (optional)", text: $tag)
                TextField("Vendor", text: $vendor)
                TextField("Purchase price", text: $price).keyboardType(.decimalPad)
                TextField("Reorder below grams (optional)", text: $reorder).keyboardType(.decimalPad)
                Text("Editing remaining grams keeps it manual until you clear that field. RFID helps recognize the same spool across printers.")
                    .font(.footnote)
            }
            .navigationTitle("Edit spool")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    if let i = store.inventory.spools.firstIndex(where: { $0.id == spool.id }) {
                        store.inventory.spools[i].name = name
                        store.inventory.spools[i].profile = profile
                        store.inventory.spools[i].tagUID = tag
                        store.inventory.spools[i].vendor = vendor
                        store.inventory.spools[i].price = Double(price.replacingOccurrences(of: ",", with: "."))
                        store.inventory.spools[i].reorderThreshold = Double(reorder.replacingOccurrences(of: ",", with: ".")) ?? 0
                        if let value = Double(grams.replacingOccurrences(of: ",", with: ".")) {
                            store.inventory.spools[i].remainingGrams = max(0, min(store.inventory.spools[i].totalGrams, value))
                            store.inventory.spools[i].manualWeight = true
                        } else { store.inventory.spools[i].manualWeight = false }
                        store.inventory.spools[i].kValue = Double(k.replacingOccurrences(of: ",", with: "."))
                    }
                    dismiss()
                }.disabled(name.isEmpty || !grams.isEmpty && Double(grams.replacingOccurrences(of: ",", with: ".")) == nil) }
            }
            .onAppear {
                name = spool.name; profile = spool.profile; tag = spool.tagUID
                vendor = spool.vendor
                if spool.reorderThreshold > 0 { reorder = String(spool.reorderThreshold) }
                if let value = spool.price { price = String(value) }
                if spool.manualWeight { grams = String(format: "%.1f", spool.remainingGrams) }
                if let value = spool.kValue { k = String(format: "%.3f", value) }
            }
        }
    }
}

extension Color {
    var hexString: String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
