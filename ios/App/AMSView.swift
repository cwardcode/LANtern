import LANternKit
import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt32(hex, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

struct AMSView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: AMSTray?

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.status.ams) { unit in
                    Section("AMS \(unit.id + 1) · humidity \(unit.humidity)") {
                        ForEach(unit.trays) { tray in trayRow(tray) }
                    }
                }
                if let ext = store.status.externalSpool {
                    Section("External spool") { trayRow(ext) }
                }
                Section {
                    Button("Unload filament") { store.send(PrinterCommand.unloadFilament()) }
                }
            }
            .navigationTitle("AMS")
            .sheet(item: $editing) { TrayEditor(tray: $0) }
        }
    }

    func trayRow(_ t: AMSTray) -> some View {
        HStack {
            Circle().fill(Color(hex: t.colorHex)).frame(width: 28, height: 28)
            VStack(alignment: .leading) {
                Text(t.type.isEmpty ? "Empty" : t.type)
                if t.remain >= 0 { Text("\(t.remain)% left").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if store.status.activeTray == t.id { Text("Active").font(.caption).foregroundStyle(.green) }
            Button("Load") { store.send(PrinterCommand.loadFilament(slot: t.id, tempC: max(t.tempMax - 20, 200))) }
                .buttonStyle(.bordered)
            Button("Edit") { editing = t }.buttonStyle(.bordered)
        }
    }
}

extension AMSTray {
    static let presets: [(type: String, idx: String, min: Int, max: Int)] = [
        ("PLA", "GFA00", 190, 240), ("PETG", "GFG00", 220, 260), ("ABS", "GFB00", 240, 280),
        ("ASA", "GFB01", 240, 280), ("TPU", "GFU01", 200, 250), ("PA", "GFN03", 260, 300),
    ]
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
            .navigationTitle("Slot \(tray.id + 1)")
            .onAppear {
                color = Color(hex: tray.colorHex)
                preset = AMSTray.presets.firstIndex { $0.type == tray.type } ?? 0
            }
            .toolbar {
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
    }
}

extension Color {
    var hex: String {
        let c = UIColor(self).cgColor.components ?? [0, 0, 0]
        let rgb = c.count >= 3 ? c : [c[0], c[0], c[0]]
        return String(format: "%02X%02X%02X", Int(rgb[0] * 255), Int(rgb[1] * 255), Int(rgb[2] * 255))
    }
}
