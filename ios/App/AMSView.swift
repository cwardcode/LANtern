import LANternKit
import SwiftUI

extension AMSTray {
    static let presets: [(type: String, idx: String, min: Int, max: Int)] = [
        ("PLA", "GFA00", 190, 240), ("PETG", "GFG00", 220, 260), ("ABS", "GFB00", 240, 280),
        ("ASA", "GFB01", 240, 280), ("TPU", "GFU01", 200, 250), ("PA", "GFN03", 260, 300),
    ]
}

struct AMSView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: AMSTray?
    @State private var dryingUnit: Int?
    @State private var replacement: SpoolReplacement?
    @State private var trends = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.status.ams.isEmpty && store.status.externalSpool == nil {
                        ContentUnavailableView("No AMS detected", systemImage: "square.stack.3d.up.slash",
                                               description: Text("Connect to your printer to see loaded filament."))
                    }
                    ForEach(store.status.ams) { unit in
                        Card(title: (0...3).contains(unit.id) ? "AMS \(unit.id + 1)" : "Unsupported AMS \(unit.id)", icon: "square.stack.3d.up.fill") {
                            HStack(spacing: 16) {
                                Label(unit.humidityPercent.map { "Humidity \($0)%" } ?? "Humidity level \(unit.humidity)",
                                      systemImage: "humidity.fill")
                                if let t = unit.temperature {
                                    Label(String(format: "%.0f°C", t), systemImage: "thermometer.medium")
                                }
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                            if !(0...3).contains(unit.id) {
                                Text("This AMS type cannot yet be controlled or mapped for printing in LANtern.")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                            if let hardware = store.status.amsHardware[unit.id] {
                                Text("Hardware: \(hardware)").font(.caption)
                            }
                            if let remaining = store.status.drying[unit.id] {
                                Text("Drying remaining: \(remaining) min").font(.caption)
                            }
                            if unit.id >= 128 && unit.id <= 135 || store.status.amsHardware[unit.id]?.contains("AMS") == true {
                                Text("Drying controls are experimental until verified on this hardware.").font(.caption).foregroundStyle(.secondary)
                                Button("Drying controls") { dryingUnit = unit.id }.buttonStyle(.bordered).disabled(!store.status.remoteDrying)
                                if !store.status.remoteDrying { Text("This firmware does not report remote drying support.").font(.caption) }
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                                ForEach(unit.trays) { slot($0) }
                            }
                        }
                    }
                    if let ext = store.status.externalSpool {
                        Card(title: "External spool", icon: "circle.dotted") {
                            HStack { slot(ext).frame(width: 80); Spacer() }
                        }
                    }
                    InventoryCard()
                    if let pending = store.inventory.replacements.first(where: { $0.printer == store.selectedPrinter }) {
                        Button("Review filament replacement") { replacement = pending }.buttonStyle(.borderedProminent)
                    }
                    if let active = store.status.ams.flatMap(\.trays).first(where: { $0.id == store.status.activeTray }) {
                        Label("Active: AMS \(active.amsId + 1) slot \(active.trayId + 1) · \(active.type)", systemImage: "checkmark.circle")
                            .font(.footnote).foregroundStyle(Color.accentGreen)
                    } else if store.status.activeTray == 254, let ext = store.status.externalSpool {
                        Label("Active: external spool · \(ext.type)", systemImage: "checkmark.circle").font(.footnote)
                    }
                    if let active = store.status.ams.flatMap(\.trays).first(where: { $0.id == store.status.activeTray }),
                       active.remain >= 0 && active.remain <= 15 {
                        Card(title: "Low filament", icon: "exclamationmark.triangle") {
                            let alternatives = Runout.alternatives(active.id, status: store.status)
                            Text(alternatives.isEmpty ? "No compatible loaded backup found." : "Compatible backups: \(alternatives.map { "AMS \($0.amsId + 1) slot \($0.trayId + 1)" }.joined(separator: ", "))")
                                .font(.footnote)
                        }
                    }
                    Button { store.send(PrinterCommand.unloadFilament()) } label: {
                        Label("Unload filament", systemImage: "arrow.up.to.line").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).disabled(store.status.isPrinting)
                }
                .padding()
            }
            .screenBackground()
            .navigationTitle("Filament")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Trends") { trends = true } } }
            .sheet(isPresented: $trends) { NavigationStack { AMSTrendsView() } }
            .sheet(item: $editing) { TrayEditor(tray: $0) }
            .sheet(item: $replacement) { item in ReplacementSheet(replacement: item) }
            .sheet(item: Binding(get: { dryingUnit.map { DryingUnit(id: $0) } }, set: { dryingUnit = $0?.id })) { DryingSheet(unit: $0.id) }
        }
    }

    func slot(_ t: AMSTray) -> some View {
        let active = store.status.activeTray == t.id
        return Menu {
            Button("Load", systemImage: "arrow.down.to.line") {
                store.send(PrinterCommand.loadFilament(slot: t.id, tempC: max(t.tempMax - 20, 200)))
            }
            Button("Edit filament", systemImage: "pencil") { editing = t }
        } label: {
            VStack(spacing: 6) {
                SpoolView(colorHex: t.colorHex, empty: t.type.isEmpty).frame(height: 54)
                Text(t.type.isEmpty ? "Empty" : t.type).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                if let k = t.kValue { Text("K \(k, specifier: "%.3f")").font(.caption2) }
                if t.remain >= 0 && !t.type.isEmpty {
                    ProgressView(value: Double(t.remain), total: 100).tint(Color(hex: t.colorHex))
                        .accessibilityLabel("AMS remaining \(t.remain) percent")
                    Text("\(t.remain)%").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(active ? Color.accentGreen : .clear, lineWidth: 2)
            )
        }
        .accessibilityLabel("AMS \(t.amsId + 1), slot \(t.trayId + 1), \(t.type.isEmpty ? "empty" : t.type)")
        .disabled(!t.supportsLegacyMapping && t.id != PrinterCommand.externalSpool)
    }
}

struct DryingUnit: Identifiable { let id: Int }

struct DryingSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let unit: Int
    @State private var filament = "PLA"
    @State private var temp = 45
    @State private var duration = 1
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            Form {
                Text("Experimental: confirm this is an AMS-HT or AMS 2 Pro and that the printer is supervised. Follow filament manufacturer limits.")
                    .font(.footnote).foregroundStyle(.orange)
                Picker("Filament", selection: $filament) {
                    ForEach(["PLA", "PETG", "ABS", "ASA", "TPU", "PA"], id: \.self) { Text($0) }
                }
                Stepper("Temperature \(temp)°C", value: $temp, in: 45...90)
                Stepper("Duration \(duration) h", value: $duration, in: 1...12)
                if let reasons = store.status.dryingReasons[unit], !reasons.isEmpty { Text("Printer drying block codes: \(reasons.map(String.init).joined(separator: ", "))").font(.caption) }
                Button("Start drying") { confirm = true }.disabled(store.status.isPrinting || !store.status.remoteDrying)
                Button("Stop drying") { store.send(PrinterCommand.stopDrying(amsId: unit)); dismiss() }
            }
            .navigationTitle("AMS drying")
            .confirmationDialog("Start drying on AMS \(unit)? The dryer will heat.", isPresented: $confirm) {
                Button("Start drying") { store.send(PrinterCommand.amsDrying(amsId: unit, filament: filament, temperature: temp, hours: duration)); dismiss() }
            }
        }
    }
}

struct TrayEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let tray: AMSTray
    @State private var preset = 0
    @State private var color = Color.gray

    var body: some View {
        NavigationStack {
            Form {
                Picker("Material", selection: $preset) {
                    ForEach(AMSTray.presets.indices, id: \.self) { Text(AMSTray.presets[$0].type).tag($0) }
                }
                ColorPicker("Color", selection: $color, supportsOpacity: false)
            }
            .navigationTitle(tray.amsId == PrinterCommand.externalSpool ? "External spool" : "Slot \(tray.trayId + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                color = Color(hex: tray.colorHex)
                preset = AMSTray.presets.firstIndex { $0.type == tray.type } ?? 0
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let p = AMSTray.presets[preset]
                        store.send(PrinterCommand.setTray(amsId: tray.amsId, trayId: tray.trayId, colorHex: color.hex,
                                                          type: p.type, infoIdx: p.idx, tempMin: p.min, tempMax: p.max))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
