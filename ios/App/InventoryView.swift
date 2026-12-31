import LANternKit
import SwiftUI

/// Tracks spools by weight; assign one to an AMS slot and prints deduct their estimated usage.
struct InventoryCard: View {
    @EnvironmentObject var store: AppStore
    @State private var adding = false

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
                        Text("\(sp.name) · \(sp.material)").font(.subheadline.weight(.semibold))
                        ProgressView(value: sp.fraction).tint(sp.remainingGrams <= store.inventory.lowThresholdGrams ? .orange : .accentGreen)
                        Text("\(Int(sp.remainingGrams)) g left").font(.caption).foregroundStyle(.secondary)
                        if sp.autoDetected { Text("Detected by AMS").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Menu {
                        ForEach(slots) { t in
                            Button("AMS \(t.amsId + 1) slot \(t.trayId + 1)") { store.assignSpool(sp.id, slot: t.id) }
                        }
                        Button("Not loaded") { store.assignSpool(sp.id, slot: nil) }
                        Button("Delete", role: .destructive) { store.inventory.spools.removeAll { $0.id == sp.id } }
                    } label: {
                        Text(sp.slot.map { "AMS \($0 / 4 + 1)·\($0 % 4 + 1)" } ?? "Unloaded").font(.caption.weight(.semibold))
                    }
                }
            }
            Button { adding = true } label: { Label("Add spool", systemImage: "plus") }.buttonStyle(.bordered)
        }
        .sheet(isPresented: $adding) { AddSpoolSheet() }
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

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Bambu PLA Basic Red)", text: $name)
                Picker("Material", selection: $material) {
                    ForEach(PrintView.materials, id: \.self) { Text($0) }
                }
                ColorPicker("Colour", selection: $color, supportsOpacity: false)
                TextField("Optional Orca filament profile", text: $profile)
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
                        store.inventory.spools.append(spool)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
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
