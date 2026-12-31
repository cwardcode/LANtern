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
                            if unit.id == 128 || unit.id == 129 {
                                Text("AMS drying commands are disabled until verified on this unit. Use the printer screen.")
                                    .font(.caption).foregroundStyle(.secondary)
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
            .sheet(item: $editing) { TrayEditor(tray: $0) }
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
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(active ? Color.accentGreen : .clear, lineWidth: 2)
            )
        }
        .disabled(!t.supportsLegacyMapping && t.id != PrinterCommand.externalSpool)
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
