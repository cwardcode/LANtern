import LANternKit
import SwiftUI

struct FirmwareView: View {
    @EnvironmentObject var store: AppStore
    @State private var releases: ProxyClient.FirmwareReleases?
    @State private var selected = ""
    @State private var busy = false
    @State private var error: String?
    @State private var filename: String?
    @State private var confirm = false
    @State private var region = false
    @State private var mqtt = false
    @State private var mqttSent = false

    var current: String { store.status.firmwareVersion.isEmpty ? store.status.firmware : store.status.firmwareVersion }
    var idle: Bool { ["IDLE", "FINISH", "FAILED"].contains(store.status.gcodeState) }
    var eligible: Bool { Firmware.mqttAvailable(current) && store.activePrinter?.machine.contains("X1") == true }

    var body: some View {
        Form {
            Section("Current printer") {
                LabeledContent("Printer", value: store.activePrinter?.display ?? "Not selected")
                LabeledContent("Firmware", value: current.isEmpty ? "Not reported" : current)
                Text("The printer must be idle and supervised. Do not power it off during an update.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !store.status.upgradeStatus.isEmpty { Text("Printer update: \(store.status.upgradeStatus) · \(store.status.upgradeProgress)%") }
                if let filename {
                    Text("Staged: \(filename)")
                    Text(store.status.upgradeStatus.isEmpty ? "Waiting for touchscreen confirmation" : "Printer reports \(store.status.upgradeStatus)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if eligible {
                Section("Experimental MQTT update") {
                    Text("The community documents 01.08.05.00 as the last MQTT target for Chinese region-locked X1 printers. Global/US printers are explicitly reported unsupported. This does not bypass Bambu authorization.")
                        .font(.footnote).foregroundStyle(.orange)
                    Toggle("I confirm this is a region-locked X1 printer", isOn: $region)
                    Button("Update firmware now (MQTT)") { mqtt = true }
                        .disabled(!region || !store.connected || !idle)
                    if mqttSent { Text("MQTT request sent. Check the printer screen; LANtern does not claim it installed.") }
                }
            }
            Section("Official offline package") {
                if !current.isEmpty && !Firmware.offlineAvailable(current) {
                    Text("Bambu says offline updates require 01.08.02.00 or newer. Use the official online update process first.")
                        .foregroundStyle(.orange)
                }
                if current.isEmpty { Text("Firmware version is not reported yet; staging is disabled until it is known.").font(.caption) }
                if let releases {
                    Picker("Version", selection: $selected) {
                        ForEach(releases.versions, id: \.self) { Text($0).tag($0) }
                    }
                    if let error = releases.error { Text(error).font(.caption) }
                }
                Button("Stage on printer SD card") { confirm = true }
                    .disabled(selected.isEmpty || busy || !store.connected || !idle || store.status.sdCard == false || current.isEmpty ||
                              (!current.isEmpty && !Firmware.offlineAvailable(current)))
                Link("Open Bambu firmware downloads", destination: URL(string: "https://bambulab.com/en/support/firmware-download/x1")!)
                if let filename { Text("Uploaded unchanged: \(filename)").font(.footnote) }
            }
            Section("Finish on printer touchscreen") {
                Text("Settings → General → Firmware Version → Update Offline. Select the package and confirm there. Do not rename or unzip it. Keep power connected for 10–20 minutes.")
                    .font(.footnote)
            }
            if busy { ProgressView("Downloading and staging firmware…") }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Firmware")
        .task { await load() }
        .confirmationDialog("Upload official firmware to the SD card?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Upload \(selected)") { Task { await stage() } }
        }
        .confirmationDialog("Send MQTT firmware update to \(Firmware.mqttLast)? This can change printer behavior.", isPresented: $mqtt, titleVisibility: .visible) {
            Button("Send update request") {
                mqttSent = store.send(PrinterCommand.firmwareMQTT(sequence: String(Int(Date().timeIntervalSince1970))))
                if !mqttSent { error = store.lastError }
            }
        }
    }

    func load() async {
        guard let proxy = store.proxy else { error = "Set a proxy URL in Settings first."; return }
        do { let r = try await proxy.firmwareReleases(); releases = r; selected = r.versions.first ?? "" }
        catch { self.error = error.localizedDescription }
    }

    func stage() async {
        guard let proxy = store.proxy else { return }
        busy = true; defer { busy = false }
        do {
            filename = try await proxy.stageFirmware(printerIP: store.printerIP, accessCode: store.accessCode, version: selected)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
