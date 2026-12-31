import LANternKit
import SwiftUI

/// The settings stored on the printer. Each switch shows what the printer reports.
struct PrinterOptionsView: View {
    @EnvironmentObject var store: AppStore
    var s: PrinterStatus { store.status }

    var body: some View {
        Form {
            Section("AI monitoring") {
                detector("Spaghetti detection", s.spaghettiDetection, .spaghetti)
                detector("First layer inspection", s.firstLayerInspection, .firstLayer)
                detector("Print monitoring", s.printingMonitor, .printing)
                detector("Build plate detection", s.buildPlateDetection, .buildPlate)
                if let level = s.haltSensitivity {
                    Picker("Pause sensitivity", selection: Binding(get: { level }, set: {
                        store.send(PrinterCommand.detector(.printing, on: s.printingMonitor ?? true, sensitivity: $0))
                    })) {
                        Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high")
                    }
                }
            }
            Section("Printing") {
                option("Recover from step loss", s.autoRecovery, .autoRecovery)
                option("Sounds", s.promptSound, .promptSound)
                row("Record prints", s.cameraRecording) { PrinterCommand.cameraRecording(on: $0) }
            }
            Section("AMS") {
                option("Filament backup (auto refill)", s.amsAutoRefill, .amsAutoRefill)
                ams("Read RFID on startup", s.amsReadOnStartup) { ($0, nil, nil) }
                ams("Read RFID on insert", s.amsReadOnInsert) { (nil, $0, nil) }
                ams("Estimate remaining filament", s.amsRemainEstimate) { (nil, nil, $0) }
            }
            Section("Printer") {
                if !s.firmware.isEmpty { LabeledContent("Firmware", value: s.firmware) }
                if !s.firmwareVersion.isEmpty { LabeledContent("Firmware version", value: s.firmwareVersion) }
                if !s.amsVersion.isEmpty { LabeledContent("AMS firmware", value: s.amsVersion) }
                if !s.amsTypes.isEmpty { LabeledContent("AMS unit IDs", value: s.amsTypes.map(String.init).joined(separator: ", ")) }
                if !s.nozzleDiameter.isEmpty { LabeledContent("Nozzle", value: "\(s.nozzleDiameter) mm \(s.nozzleType)") }
                if !s.wifiSignal.isEmpty { LabeledContent("Wi-Fi signal", value: s.wifiSignal) }
                if let sd = s.sdCard { LabeledContent("SD card", value: sd ? "Inserted" : "Missing") }
            }
            Section("Hardware capabilities") {
                NavigationLink("Firmware updates") { FirmwareView() }
                Text("AMS drying stays disabled until verified for this printer and firmware.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("Bambu firmware and hardware documentation", destination: URL(string: "https://wiki.bambulab.com/en/x1/manual/X1-X1C-firmware-release-history")!)
            }
        }
        .disabled(!store.connected || !store.hasPrinterStatus)
        .navigationTitle("Printer options")
    }

    /// Switches the printer hasn't reported are hidden rather than guessed.
    @ViewBuilder
    private func row(_ name: String, _ value: Bool?, _ command: @escaping (Bool) -> [String: Any]) -> some View {
        if let value {
            Toggle(name, isOn: Binding(get: { value }, set: { store.send(command($0)) }))
        }
    }

    private func detector(_ name: String, _ value: Bool?, _ detector: PrinterCommand.Detector) -> some View {
        row(name, value) {
            PrinterCommand.detector(detector, on: $0, sensitivity: detector == .printing ? s.haltSensitivity : nil)
        }
    }

    private func option(_ name: String, _ value: Bool?, _ option: PrinterCommand.Option) -> some View {
        row(name, value) { PrinterCommand.option(option, on: $0) }
    }

    /// The AMS command sets all three together, so unchanged values are resent from the report.
    private func ams(_ name: String, _ value: Bool?,
                     _ change: @escaping (Bool) -> (Bool?, Bool?, Bool?)) -> some View {
        row(name, value) {
            let new = change($0)
            return PrinterCommand.amsSettings(amsId: -1,
                                              readOnStartup: new.0 ?? s.amsReadOnStartup ?? true,
                                              readOnInsert: new.1 ?? s.amsReadOnInsert ?? true,
                                              remainingEstimate: new.2 ?? s.amsRemainEstimate ?? true)
        }
    }
}
