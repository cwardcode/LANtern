import LANternKit
import SwiftUI

/// Manual motion, extrusion, calibration and G-code console.
struct ToolsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var step = 10.0
    @State private var extrudeMM = 10.0
    @State private var calibration: PrinterCommand.Calibration = [.bedLeveling]
    @State private var gcode = ""
    @State private var confirmCalibrate = false
    @State private var confirmGcode = false
    @AppStorage("gcodeMacros") private var macros = ""
    @State private var history = false

    private var toolsAvailable: Bool {
        store.connected && store.hasPrinterStatus && ["IDLE", "FINISH"].contains(store.status.gcodeState)
    }

    var calibrationNames: String {
        let choices: [(PrinterCommand.Calibration, String)] = [(.bedLeveling, "Bed leveling"), (.vibration, "Vibration compensation"),
                                                               (.motorNoise, "Motor noise cancellation"), (.lidar, "Lidar")]
        return choices.filter { calibration.contains($0.0) }.map(\.1).joined(separator: ", ")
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
                    .buttonStyle(.bordered).disabled(store.status.nozzle < 170)
                    if store.status.nozzle < 170 { Text("Heat the nozzle to at least 170°C before extrusion.").font(.caption).foregroundStyle(.orange) }
                }
                Section("Calibration") {
                    toggle("Bed leveling", .bedLeveling)
                    toggle("Vibration compensation", .vibration)
                    toggle("Motor noise cancellation", .motorNoise)
                    Button("Run calibration") { confirmCalibrate = true }.disabled(calibration.isEmpty)
                    Link("Flow ratio and K-value guidance", destination: URL(string: "https://wiki.bambulab.com/en/software/bambu-studio/calibration_pa")!)
                    Text("Flow ratio and K-value are filament-specific. X1 automatic flow dynamics can calibrate the first filament; other filaments use their saved/manual values.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("G-code console") {
                    TextField("e.g. M106 P1 S255", text: $gcode, axis: .vertical)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Send") { confirmGcode = true }
                        .disabled(gcode.trimmingCharacters(in: .whitespaces).isEmpty)
                    TextField("Saved macro", text: $macros, axis: .vertical).font(.caption.monospaced())
                    Button("Use saved macro") { gcode = macros }.disabled(macros.isEmpty)
                }
            }
            .disabled(!toolsAvailable)
            .navigationTitle("Tools")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { Button("Calibration history") { history = true } }
            }
            .sheet(isPresented: $history) { NavigationStack { CalibrationHistoryView() } }
            .confirmationDialog("Run calibration? The printer will move and heat.", isPresented: $confirmCalibrate,
                                titleVisibility: .visible) {
                Button("Run") {
                    if store.send(PrinterCommand.calibrate(calibration)) {
                        store.recordCalibration(calibrationNames, result: "Request sent; not confirmed")
                    }
                }
            }
            .confirmationDialog("Send G-code to \(store.activePrinter?.display ?? "printer")? It may move or heat the printer.", isPresented: $confirmGcode, titleVisibility: .visible) {
                Button("Send") { store.send(PrinterCommand.gcode(gcode)); gcode = "" }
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
