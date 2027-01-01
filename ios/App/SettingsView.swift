import SwiftUI
import LANternKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var scanning = false
    @State private var found: [String] = []
    @State private var exporting = false
    @State private var document: BackupFile?
    @State private var resetPin = false
    @AppStorage("quietHours") private var quietHours = false
    @AppStorage("alertsFinished") private var alertsFinished = true
    @AppStorage("alertsFailed") private var alertsFailed = true
    @AppStorage("alertsRunout") private var alertsRunout = true
    @AppStorage("alertsFirstLayer") private var alertsFirstLayer = true
    @AppStorage("powerURL") private var powerURL = ""
    @State private var sensorURL = ""
    @State private var sensorToken = ""
    @State private var sensorTemp = "temperature"
    @State private var sensorHumidity = "humidity"
    @State private var alertFinished = true
    @State private var alertFailed = true
    @State private var alertRunout = true
    @State private var alertFirstLayer = true
    @State private var alertQuiet = false
    @State private var escalation = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Printers") {
                    Picker("Active printer", selection: Binding(get: { store.selectedPrinter ?? store.printers.first?.id },
                                                               set: { if let id = $0, let p = store.printers.first(where: { $0.id == id }) { store.select(p) } })) {
                        ForEach(store.printers) { p in Text(p.display).tag(Optional(p.id)) }
                    }
                    ForEach(store.printers) { p in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.display); Text(p.ip.isEmpty ? "Not configured" : p.ip).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.snapshots[p.id]?.connected == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            Button("Select") { store.select(p) }.buttonStyle(.bordered)
                        }
                    }
                    .onDelete { offsets in for i in offsets { store.removePrinter(store.printers[i].id) } }
                    Button("Add printer") { store.addPrinter(PrinterProfile(name: "Printer \(store.printers.count + 1)")) }
                }
                Section {
                    HStack {
                        Image(systemName: store.connected ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(store.connected ? Color.accentGreen : .secondary)
                        Text(store.selectedPrinter.map { store.health($0) } ?? "Not connected")
                    }
                    if let date = store.status.amsReceived { Text("AMS last reported: \(date.formatted(date: .omitted, time: .shortened))").font(.caption) }
                    if let date = store.status.temperaturesReceived { Text("Temperatures last reported: \(date.formatted(date: .omitted, time: .shortened))").font(.caption) }
                }
                Section {
                    if let id = store.selectedPrinter, let i = store.printers.firstIndex(where: { $0.id == id }) {
                        TextField("Printer name", text: $store.printers[i].name)
                            .onSubmit { store.persistFleet() }
                        Picker("Machine profile", selection: $store.printers[i].machine) {
                            ForEach(["Bambu Lab X1 Carbon 0.4 nozzle", "Bambu Lab P1S 0.4 nozzle", "Bambu Lab P1P 0.4 nozzle", "Bambu Lab A1 0.4 nozzle", "Bambu Lab A1 mini 0.4 nozzle"], id: \.self) { Text($0).tag($0) }
                        }
                    }
                    TextField("IP address", text: $store.printerIP).keyboardType(.decimalPad)
                    SecureField("Access code", text: $store.accessCode)
                    TextField("Serial number (auto-detected)", text: $store.serial).textInputAutocapitalization(.characters)
                    Button {
                        Task { scanning = true; found = await PrinterDiscovery.scan(); scanning = false }
                    } label: {
                        HStack { Label("Find printer on network", systemImage: "dot.radiowaves.left.and.right"); if scanning { Spacer(); ProgressView() } }
                    }
                    ForEach(found, id: \.self) { ip in
                        Button(ip) { store.printerIP = ip }
                    }
                } header: { Text("Printer (LAN mode)") } footer: {
                    Text("Find the access code on the printer: Settings › WLAN. Leave the serial blank to detect it automatically.")
                }
                Section {
                    TextField("URL", text: $store.proxyURL).textInputAutocapitalization(.never).keyboardType(.URL)
                    SecureField("API token", text: $store.proxyToken)
                } header: { Text("Slicing proxy") } footer: {
                    Text("The LANtern Docker service on your home server. Set the same token here and in the proxy .env file.")
                }
                Section("Costs") {
                    Stepper("Filament: \(store.costs.filamentPerKg, specifier: "%.2f") per kg", value: $store.costs.filamentPerKg, in: 0...200, step: 1)
                    Stepper("Electricity: \(store.costs.electricityPerKWh, specifier: "%.2f") per kWh", value: $store.costs.electricityPerKWh, in: 0...10, step: 0.05)
                    Stepper("Printer: \(Int(store.costs.watts)) W", value: $store.costs.watts, in: 0...2000, step: 10)
                    Button("Save costs") { store.saveCosts() }
                }
                Section("Printer care") { NavigationLink("Maintenance reminders") { MaintenanceView() } }
                Section("Support") {
                    NavigationLink("Knowledge base") { KnowledgeView() }
                    NavigationLink("Offline help") { HelpView() }
                    NavigationLink("Diagnostics") { DiagnosticsView() }
                    NavigationLink("Backup & restore") { BackupView() }
                    NavigationLink("Firmware updates") { FirmwareView() }
                    Button("Export printer setup (no credentials)") {
                        if let p = store.activePrinter {
                            var safe = p; safe.proxyURL = LANternBackup.sanitizedURL(safe.proxyURL)
                            if let data = try? JSONEncoder().encode(safe) { document = BackupFile(data: data); exporting = true }
                        }
                    }
                }
                Section("Notifications") {
                    Toggle("Print finished", isOn: $alertsFinished)
                    Toggle("Print failed", isOn: $alertsFailed)
                    Toggle("Filament runout", isOn: $alertsRunout)
                    Toggle("First layer ready to review", isOn: $alertsFirstLayer)
                    Toggle("Quiet hours (22:00–07:00)", isOn: $quietHours)
                }
                Section("This printer’s alerts") {
                    Toggle("Finished", isOn: $alertFinished)
                    Toggle("Failed", isOn: $alertFailed)
                    Toggle("Runout", isOn: $alertRunout)
                    Toggle("First layer", isOn: $alertFirstLayer)
                    Toggle("Quiet hours", isOn: $alertQuiet)
                    Stepper("Escalate after \(escalation) min (0 off)", value: $escalation, in: 0...60)
                    Button("Save printer alerts") {
                        if let id = store.selectedPrinter {
                            var settings = AlertSettings(finished: alertFinished, failed: alertFailed, runout: alertRunout, quiet: alertQuiet, escalationMinutes: escalation)
                            settings.firstLayer = alertFirstLayer; store.alertSettings[id] = settings
                        }
                    }
                }
                Section("Optional room sensor") {
                    TextField("Home Assistant state URL", text: $sensorURL).keyboardType(.URL)
                    SecureField("Optional bearer token", text: $sensorToken)
                    TextField("Temperature field", text: $sensorTemp)
                    TextField("Humidity field", text: $sensorHumidity)
                    Button("Save and refresh") {
                        if let id = store.selectedPrinter {
                            _ = Keychain.set("sensorToken.\(id.uuidString)", sensorToken)
                            store.sensors[id] = SensorSettings(url: sensorURL, token: "", temperature: sensorTemp, humidity: sensorHumidity)
                        }
                        Task { await store.refreshSensor() }
                    }
                }
                Section("Print journal") {
                    Toggle("Automatic camera timeline", isOn: $store.journalCaptures)
                    Text("Captures start, first layer and completion for prints started from LANtern. The proxy must be able to reach the camera; camera failures do not stop a print.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("To capture while the phone is offline, set JOURNAL_CAPTURE=true on the proxy; LANtern imports those frames when it reconnects.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Model downloads") {
                    Toggle("Save downloads to local library", isOn: $store.autoSaveDownloads)
                    NavigationLink("Download manager") { DownloadManagerView() }
                }
                Section("Optional power control") {
                    TextField("Home Assistant webhook URL", text: $powerURL).keyboardType(.URL).textInputAutocapitalization(.never)
                    Text("Use your own webhook; LANtern never powers off automatically. The endpoint must implement your safety checks.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open power control") { if let url = URL(string: powerURL) { UIApplication.shared.open(url) } }.disabled(URL(string: powerURL)?.scheme == nil)
                }
                Section {
                    Toggle("Show adult (NSFW) models", isOn: $store.showNSFW)
                } header: { Text("Models") } footer: {
                    Text("Includes mature content in browse and search results on sites that flag it.")
                }
                Section {
                    Button("Save & reconnect") { store.saveSettings(); store.connect() }.fontWeight(.semibold)
                    Button("Reset printer certificate pin") { resetPin = true }.disabled(store.printerIP.isEmpty)
                    if let e = store.saveError ?? store.lastError { Text(e).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                if let id = store.selectedPrinter {
                    let a = store.alertSettings[id] ?? AlertSettings()
                    alertFinished = a.finished; alertFailed = a.failed; alertRunout = a.runout; alertQuiet = a.quiet; escalation = a.escalationMinutes; alertFirstLayer = a.firstLayer
                    let s = store.sensors[id] ?? SensorSettings()
                    sensorURL = s.url; sensorToken = Keychain.get("sensorToken.\(id.uuidString)") ?? s.token; sensorTemp = s.temperature; sensorHumidity = s.humidity
                }
            }
            .confirmationDialog("Reset this printer’s certificate pin?", isPresented: $resetPin, titleVisibility: .visible) {
                Button("Reset pin", role: .destructive) {
                    guard !store.printerIP.isEmpty else { return }
                    _ = Keychain.set("printerPin.\(store.printerIP)", "")
                    store.connect()
                }
            } message: { Text("Only reset after verifying an intentional printer certificate change.") }
            .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "LANtern-printer") { _ in }
        }
    }
}
