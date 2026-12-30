import LANternKit
import SwiftUI

/// Manual motion, extrusion, calibration, G-code console and AMS settings.
struct ToolsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var step = 10.0
    @State private var extrudeMM = 10.0
    @State private var calibration: PrinterCommand.Calibration = [.bedLeveling]
    @State private var gcode = ""
    @State private var readOnStartup = true
    @State private var readOnInsert = true
    @State private var remainingEstimate = true
    @State private var confirmCalibrate = false

    private var toolsAvailable: Bool {
        store.connected && store.hasPrinterStatus && ["IDLE", "FINISH"].contains(store.status.gcodeState)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Move (\(Int(step)) mm)") {
                    Picker("Step", selection: $step) {
                        ForEach([1.0, 10.0, 50.0], id: \.self) { Text("\(Int($0)) mm").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        jog("X−", .x, -1); jog("X+", .x, 1)
                        jog("Y−", .y, -1); jog("Y+", .y, 1)
                    }
                    HStack {
                        jog("Z−", .z, -1); jog("Z+", .z, 1)
                        Button("Home") { store.send(PrinterCommand.home()) }.buttonStyle(.bordered)
                    }
                }
                Section("Extruder") {
                    Stepper("\(Int(extrudeMM)) mm", value: $extrudeMM, in: 5...100, step: 5)
                    HStack {
                        Button("Extrude") { store.send(PrinterCommand.extrude(mm: extrudeMM)) }
                        Spacer()
                        Button("Retract") { store.send(PrinterCommand.extrude(mm: -extrudeMM)) }
                    }
                    .buttonStyle(.bordered)
                }
                Section("Calibration") {
                    toggle("Bed leveling", .bedLeveling)
                    toggle("Vibration compensation", .vibration)
                    toggle("Motor noise cancellation", .motorNoise)
                    Button("Run calibration") { confirmCalibrate = true }.disabled(calibration.isEmpty)
                }
                Section("AMS settings") {
                    Toggle("Read RFID on startup", isOn: $readOnStartup)
                    Toggle("Read RFID on insert", isOn: $readOnInsert)
                    Toggle("Estimate remaining filament", isOn: $remainingEstimate)
                    Button("Apply to AMS 1") {
                        store.send(PrinterCommand.amsSettings(amsId: 0, readOnStartup: readOnStartup,
                                                              readOnInsert: readOnInsert, remainingEstimate: remainingEstimate))
                    }
                }
                Section("G-code console") {
                    TextField("e.g. M106 P1 S255", text: $gcode, axis: .vertical)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Send") { store.send(PrinterCommand.gcode(gcode + "\n")); gcode = "" }
                        .disabled(gcode.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .disabled(!toolsAvailable)
            .navigationTitle("Tools")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Run calibration? The printer will move and heat.", isPresented: $confirmCalibrate,
                                titleVisibility: .visible) {
                Button("Run") { store.send(PrinterCommand.calibrate(calibration)) }
            }
            .safeAreaInset(edge: .bottom) {
                if !toolsAvailable {
                    Text("Tools require a connected printer reporting idle or finished.")
                        .font(.footnote).padding(8)
                        .frame(maxWidth: .infinity).background(.thinMaterial)
                }
            }
        }
    }

    func jog(_ label: String, _ axis: PrinterCommand.Axis, _ dir: Double) -> some View {
        Button(label) { store.send(PrinterCommand.jog(axis, mm: dir * step)) }
            .buttonStyle(.bordered).frame(maxWidth: .infinity)
    }

    func toggle(_ name: String, _ flag: PrinterCommand.Calibration) -> some View {
        Toggle(name, isOn: Binding(get: { calibration.contains(flag) },
                                   set: { if $0 { calibration.insert(flag) } else { calibration.remove(flag) } }))
    }
}
