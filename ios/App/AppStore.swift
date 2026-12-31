import CocoaMQTT
import Foundation
import LANternKit
import Security
import UserNotifications

/// The sliced file behind the last print LANtern started.
struct ActivePrint: Codable {
    let title: String
    let sdPath: String
    let plate: Int
}

/// Holds connection settings and the live printer state.
@MainActor
final class AppStore: ObservableObject {
    @Published var status = PrinterStatus()
    @Published var connected = false
    @Published var hasPrinterStatus = false
    @Published var lastError: String?
    @Published var saveError: String?

    @Published var printerIP = UserDefaults.standard.string(forKey: "ip") ?? ""
    @Published var serial = UserDefaults.standard.string(forKey: "serial") ?? ""
    @Published var proxyURL = UserDefaults.standard.string(forKey: "proxy") ?? "http://homeassistant.local:8787"
    @Published var showNSFW = UserDefaults.standard.bool(forKey: "nsfw") {
        didSet { UserDefaults.standard.set(showNSFW, forKey: "nsfw") }
    }
    @Published var accessCode = Keychain.get("accessCode") ?? ""
    @Published var proxyToken = Keychain.get("proxyToken") ?? ""

    private static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let libraryFile = JSONFile<Library>(AppStore.docs.appendingPathComponent("library.json"))
    private let inventoryFile = JSONFile<Inventory>(AppStore.docs.appendingPathComponent("inventory.json"))
    private let presetsFile = JSONFile<[PrintPreset]>(AppStore.docs.appendingPathComponent("presets.json"))
    @Published var library = Library() { didSet { libraryFile.save(library) } }
    @Published var inventory = Inventory() { didSet { inventoryFile.save(inventory) } }
    @Published var presets: [PrintPreset] = [] { didSet { presetsFile.save(presets) } }
    @Published var lastSlice: SliceJob?
    @Published var printers: [PrinterProfile] = [] { didSet { persistFleet() } }
    @Published var selectedPrinter: UUID?
    @Published var snapshots: [UUID: PrinterSnapshot] = [:]
    @Published var queue: [QueueItem] = []
    @Published var models: [LocalModel] = []
    @Published var maintenance: [Maintenance] = []
    @Published var costs = CostSettings()
    @Published var serviceChecks: [String: Date] = [:]
    @Published var serviceFailures: [String: String] = [:]
    @Published var proxyTelemetry: [UUID: ProxyClient.PrinterTelemetry] = [:]
    @Published var journalCaptures = UserDefaults.standard.bool(forKey: "journalCaptures") {
        didSet { UserDefaults.standard.set(journalCaptures, forKey: "journalCaptures") }
    }

    private var clients: [UUID: CocoaMQTT] = [:]
    private let liveActivity = LiveActivityManager()
    private var warnedLowSlots: [UUID: Set<Int>] = [:]
    private var warnedRunout = Set<UUID>()
    private var fleetFile: URL { Self.docs.appendingPathComponent("fleet.json") }
    private var captureInProgress = Set<String>()
    private var journalSync = Set<UUID>()
    private var queueFile: URL { Self.docs.appendingPathComponent("queue.json") }
    private var modelFile: URL { Self.docs.appendingPathComponent("models.json") }
    private var maintenanceFile: URL { Self.docs.appendingPathComponent("maintenance.json") }
    private var costsFile: URL { Self.docs.appendingPathComponent("costs.json") }
    var localModelsDir: URL { Self.docs.appendingPathComponent("models", isDirectory: true) }

    func journalPhoto(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return Self.docs.appendingPathComponent("journal").appendingPathComponent(name)
    }

    func saveJournalPhoto(_ data: Data) throws -> String {
        let dir = Self.docs.appendingPathComponent("journal")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).jpg"
        try data.write(to: dir.appendingPathComponent(name), options: .atomic)
        return name
    }

    var activePrinter: PrinterProfile? { printers.first { $0.id == selectedPrinter } }
    var history: [PrintRecord] { library.history.filter { $0.printerID == selectedPrinter || $0.printerID == nil && selectedPrinter == printers.first?.id } }
    var activeQueue: [QueueItem] { queue.filter { $0.printerID == selectedPrinter } }

    func estimateCost(_ job: SliceJob, mapping: [Int]) -> Double {
        let ids = mapping.map { scopedInventory.spool(inSlot: $0)?.id }
        return inventory.cost(grams: job.filamentInfo.map(\.usedG), spoolIDs: ids, fallback: costs.filamentPerKg) +
            costs.estimate(grams: 0, seconds: job.prediction ?? 0)
    }
    func health(_ id: UUID) -> String {
        guard let s = snapshots[id] else { return "Offline" }
        if !s.connected { return "Offline" }
        if !s.fresh { return s.received == nil ? "Waiting" : "Stale" }
        return s.status.gcodeState
    }

    func checkService(_ key: String, success: Bool, message: String = "") {
        if success { serviceChecks[key] = Date(); serviceFailures[key] = nil }
        else { serviceFailures[key] = message }
    }
    var scopedInventory: Inventory {
        var scoped = inventory
        scoped.spools = scoped.spools.filter { !$0.archived && ($0.printerID == selectedPrinter || $0.printerID == nil && selectedPrinter == printers.first?.id) }
        return scoped
    }

    init() {
        library = libraryFile.load(default: Library())
        inventory = inventoryFile.load(default: Inventory())
        presets = presetsFile.load(default: [])
        printers = JSONFile<[PrinterProfile]>(fleetFile).load(default: [])
        if printers.isEmpty {
            let legacy = PrinterProfile(name: "Printer", ip: printerIP, serial: serial, proxyURL: proxyURL)
            printers = [legacy]
            selectedPrinter = legacy.id
            if let code = Keychain.get("accessCode") { _ = Keychain.set("accessCode.\(legacy.id.uuidString)", code) }
            if let token = Keychain.get("proxyToken") { _ = Keychain.set("proxyToken.\(legacy.id.uuidString)", token) }
            persistFleet()
        } else {
            selectedPrinter = UserDefaults.standard.string(forKey: "selectedPrinter").flatMap(UUID.init(uuidString:)) ?? printers.first?.id
        }
        if let p = activePrinter { select(p, connectNow: false) }
        queue = JSONFile<[QueueItem]>(queueFile).load(default: [])
        models = JSONFile<[LocalModel]>(modelFile).load(default: [])
        maintenance = JSONFile<[Maintenance]>(maintenanceFile).load(default: [])
        costs = JSONFile<CostSettings>(costsFile).load(default: CostSettings())
        try? FileManager.default.createDirectory(at: localModelsDir, withIntermediateDirectories: true)
        for i in library.history.indices where !library.history[i].terminal && library.history[i].started != nil {
            library.history[i].recoveryNote = "App restarted; waiting for fresh printer status. The outcome is unknown until confirmed."
        }
        if let id = selectedPrinter, let data = UserDefaults.standard.data(forKey: "lastSlice.\(id.uuidString)") ?? (id == printers.first?.id ? UserDefaults.standard.data(forKey: "lastSlice") : nil) {
            lastSlice = try? JSONDecoder().decode(SliceJob.self, from: data)
        }
        liveActivity.register = { [weak self] kind, token, serial in
            guard let self else { return }
            if kind == "start" {
                for printer in self.printers where !printer.serial.isEmpty {
                    let proxy = self.proxy(for: printer)
                    _ = try? await proxy?.registerPush(kind: kind, token: token, serial: printer.serial)
                }
            } else {
                let printer = self.printers.first { $0.serial == serial } ?? (serial == nil ? self.activePrinter : nil)
                if let printer { _ = try? await self.proxy(for: printer)?.registerPush(kind: kind, token: token, serial: printer.serial) }
            }
        }
        liveActivity.observe()
        #if DEBUG
        if ProcessInfo.processInfo.environment["LANTERN_DOCS"] == "1" {
            let p = PrinterProfile(name: "X1 Carbon", ip: "192.0.2.10", serial: "DEMO123", proxyURL: "http://192.0.2.20:8787")
            printers = [p]; selectedPrinter = p.id
            printerIP = p.ip; serial = p.serial; proxyURL = p.proxyURL
            connected = true; hasPrinterStatus = true
            status.apply(report: ["print": ["gcode_state": "RUNNING", "mc_percent": 42, "mc_remaining_time": 86,
                "layer_num": 84, "total_layer_num": 200, "subtask_name": "Desk organizer", "nozzle_temper": 220.0,
                "nozzle_target_temper": 220.0, "bed_temper": 55.0, "bed_target_temper": 55.0, "chamber_temper": 30.0,
                "spd_lvl": 2, "wifi_signal": "-48 dBm", "ams": ["tray_now": "0", "ams": [["id": "0", "humidity": "2", "humidity_raw": "24", "temp": "27",
                    "tray": [["id": "0", "tray_type": "PLA", "tray_color": "2E8B57FF", "remain": 72],
                             ["id": "1", "tray_type": "PLA", "tray_color": "FFAA33FF", "remain": 48],
                             ["id": "2", "tray_type": "PETG", "tray_color": "4477DDFF", "remain": 90],
                             ["id": "3", "tray_type": "PLA", "tray_color": "EEEEEEFF", "remain": 25]]]]]]])
            snapshots[p.id] = PrinterSnapshot(status: status, connected: true, received: Date())
            models = [LocalModel(name: "Desk organizer", file: "demo.3mf"), LocalModel(name: "Cable clips", file: "clips.stl")]
            queue = [QueueItem(printerID: p.id, title: "Cable clips", file: models[1].id.uuidString, plate: 1, note: "Textured plate")]
            if let first = models.first { var m = first; m.tags = ["workspace", "PLA"]; models[0] = m }
        }
        #endif
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.expireSubmissions()
                if let self { await self.refreshProxyTelemetry() }
                if self?.journalCaptures == true, let id = self?.selectedPrinter,
                   let record = self?.history.first(where: { $0.printerID == id && $0.started != nil && Date().timeIntervalSince($0.date) < 7200 }) {
                    self?.syncJournal(record.id, printer: id)
                }
            }
        }
    }

        func persistFleet() {
            JSONFile<[PrinterProfile]>(fleetFile).save(printers)
            if let id = selectedPrinter { UserDefaults.standard.set(id.uuidString, forKey: "selectedPrinter") }
        }

        func addPrinter(_ printer: PrinterProfile) {
            printers.append(printer); persistFleet(); select(printer)
        }

        func removePrinter(_ id: UUID) {
            guard printers.count > 1 else { return }
            clients[id]?.disconnect(); clients[id] = nil; snapshots[id] = nil
            printers.removeAll { $0.id == id }
            if selectedPrinter == id, let first = printers.first { select(first) }
            persistFleet()
        }

        func select(_ printer: PrinterProfile, connectNow: Bool = true) {
            selectedPrinter = printer.id
            printerIP = printer.ip; serial = printer.serial; proxyURL = printer.proxyURL
            accessCode = Keychain.get("accessCode.\(printer.id.uuidString)") ?? (printers.count == 1 ? Keychain.get("accessCode") ?? "" : "")
            proxyToken = Keychain.get("proxyToken.\(printer.id.uuidString)") ?? (printers.count == 1 ? Keychain.get("proxyToken") ?? "" : "")
            let snapshot = snapshots[printer.id] ?? PrinterSnapshot()
            status = snapshot.status; connected = snapshot.connected; hasPrinterStatus = snapshot.connected && snapshot.fresh; lastError = snapshot.error
            if let data = UserDefaults.standard.data(forKey: "lastSlice.\(printer.id.uuidString)") { lastSlice = try? JSONDecoder().decode(SliceJob.self, from: data) }
            else { lastSlice = nil }
            if !printer.serial.isEmpty { clients[printer.id]?.subscribe("device/\(printer.serial)/report") }
            persistFleet()
            if connectNow && snapshots[printer.id]?.connected != true { connect() }
        }

        func saveQueue() { JSONFile<[QueueItem]>(queueFile).save(queue) }
        func saveModels() { JSONFile<[LocalModel]>(modelFile).save(models) }
        func saveMaintenance() { JSONFile<[Maintenance]>(maintenanceFile).save(maintenance) }
        func saveCosts() { JSONFile<CostSettings>(costsFile).save(costs) }

        func backup(includeFiles: Bool = true) throws -> Data {
            var safe = printers
            for i in safe.indices { safe[i].proxyURL = LANternBackup.sanitizedURL(safe[i].proxyURL) }
            let files = try includeFiles ? models.map { LANternBackup.ModelFile(name: $0.file, data: try Data(contentsOf: modelURL($0))) } : []
            let data = LANternBackup(printers: safe, selectedPrinter: selectedPrinter, presets: presets, queue: queue,
                                     models: includeFiles ? models : [], files: files, maintenance: maintenance, costs: costs, inventory: inventory)
            if !includeFiles {
                var copy = data; copy.queue = []; return try JSONEncoder().encode(copy)
            }
            return try JSONEncoder().encode(data)
        }

        func restore(_ data: Data) throws {
            let backup = try JSONDecoder().decode(LANternBackup.self, from: data)
            try backup.validate()
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }
            for file in backup.files { try file.data.write(to: temp.appendingPathComponent(file.name), options: .atomic) }
            for c in clients.values { c.disconnect() }
            clients.removeAll(); snapshots.removeAll()
            try FileManager.default.createDirectory(at: localModelsDir, withIntermediateDirectories: true)
            for file in backup.files {
                let dest = localModelsDir.appendingPathComponent(file.name)
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: temp.appendingPathComponent(file.name), to: dest)
            }
            printers = backup.printers; selectedPrinter = backup.selectedPrinter ?? printers.first?.id
            presets = backup.presets; queue = backup.queue; models = backup.models
            maintenance = backup.maintenance; costs = backup.costs; inventory = backup.inventory
            saveQueue(); saveModels(); saveMaintenance(); saveCosts(); persistFleet()
            if let p = activePrinter { select(p, connectNow: false) }
        }

        func assignSpool(_ id: UUID, slot: Int?) {
            if let slot, let printer = selectedPrinter {
                for i in inventory.spools.indices where inventory.spools[i].slot == slot && (inventory.spools[i].printerID == printer || inventory.spools[i].printerID == nil) {
                    inventory.spools[i].slot = nil
                }
            }
            if let i = inventory.spools.firstIndex(where: { $0.id == id }) {
                inventory.spools[i].printerID = selectedPrinter; inventory.spools[i].slot = slot
                inventory.event(id, selectedPrinter, slot, slot == nil ? "Marked not loaded" : "Assigned to slot")
            }
        }

    func markSpoolEmpty(_ id: UUID) {
        if let i = inventory.spools.firstIndex(where: { $0.id == id }) {
            inventory.spools[i].remainingGrams = 0; inventory.spools[i].manualWeight = true
            inventory.event(id, inventory.spools[i].printerID, inventory.spools[i].slot, "Marked empty")
        }
    }

    func lastSuccessful(_ title: String) -> PrintRecord? {
        library.successful(model: nil, title: title, printer: selectedPrinter)
    }

    func lastSuccessful(model: ModelSummary) -> PrintRecord? {
        library.successful(model: model.marketplaceIdentity, title: model.title, printer: selectedPrinter)
    }

    func lastSuccessful(modelID: String, title: String) -> PrintRecord? {
        library.successful(model: modelID, title: title, printer: selectedPrinter)
    }

        func addQueue(_ item: QueueItem) { queue.append(item); saveQueue() }
        func removeQueue(_ id: UUID) { queue.removeAll { $0.id == id }; saveQueue() }
        func moveQueue(_ offsets: IndexSet, _ destination: Int) {
            let ids = activeQueue.map(\.id)
            var subset = activeQueue
            subset.move(fromOffsets: offsets, toOffset: destination)
            var remaining = subset
            queue = queue.map { item in ids.contains(item.id) ? remaining.removeFirst() : item }
            saveQueue()
        }

        func addModel(_ url: URL, name: String) throws {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let ext = url.pathExtension.isEmpty ? "3mf" : url.pathExtension
            let file = "\(id.uuidString).\(ext)"
            try FileManager.default.copyItem(at: url, to: localModelsDir.appendingPathComponent(file))
            models.insert(LocalModel(name: name, file: file), at: 0); saveModels()
        }

        func modelURL(_ model: LocalModel) -> URL { localModelsDir.appendingPathComponent(model.file) }

        func removeModel(_ model: LocalModel) {
            try? FileManager.default.removeItem(at: modelURL(model))
            models.removeAll { $0.id == model.id }; saveModels()
            queue.removeAll { $0.file == model.id.uuidString }; saveQueue()
        }
    func rememberSlice(_ job: SliceJob) {
        lastSlice = job
        if let id = selectedPrinter { UserDefaults.standard.set(try? JSONEncoder().encode(job), forKey: "lastSlice.\(id.uuidString)") }
    }

    func savePreset(_ preset: PrintPreset) {
        if let i = presets.firstIndex(where: { $0.id == preset.id }) { presets[i] = preset }
        else { presets.insert(preset, at: 0) }
    }

    /// The file being printed, if LANtern started it (the printer doesn't report a usable path).
    var currentPrint: ActivePrint? {
        guard let id = selectedPrinter, let data = UserDefaults.standard.data(forKey: "activePrint.\(id.uuidString)") ?? (id == printers.first?.id ? UserDefaults.standard.data(forKey: "activePrint") : nil),
              let print = try? JSONDecoder().decode(ActivePrint.self, from: data),
              print.title == status.jobName else { return nil }
        return print
    }

    var proxy: ProxyClient? {
        URL(string: proxyURL).map { ProxyClient(baseURL: $0, token: proxyToken) }
    }

    func proxy(for printer: PrinterProfile) -> ProxyClient? {
        let token = Keychain.get("proxyToken.\(printer.id.uuidString)") ?? (printer.id == printers.first?.id ? Keychain.get("proxyToken") ?? "" : "")
        return URL(string: printer.proxyURL).map { ProxyClient(baseURL: $0, token: token) }
    }

    func saveSettings() {
        guard let id = selectedPrinter, let i = printers.firstIndex(where: { $0.id == id }) else { return }
        if !printerIP.isEmpty, printers.contains(where: { $0.id != id && $0.ip.caseInsensitiveCompare(printerIP) == .orderedSame }) {
            saveError = "That IP is already assigned to another printer."; return
        }
        if !serial.isEmpty, printers.contains(where: { $0.id != id && $0.serial == serial }) {
            saveError = "That serial is already assigned to another printer."; return
        }
        printers[i].ip = printerIP; printers[i].serial = serial; printers[i].proxyURL = proxyURL
        persistFleet()
        UserDefaults.standard.set(printerIP, forKey: "ip")
        UserDefaults.standard.set(serial, forKey: "serial")
        UserDefaults.standard.set(proxyURL, forKey: "proxy")
        let codeSaved = Keychain.set("accessCode.\(id.uuidString)", accessCode)
        let tokenSaved = Keychain.set("proxyToken.\(id.uuidString)", proxyToken)
        saveError = codeSaved && tokenSaved ? nil
            : "Couldn't save the access code or token to the Keychain. They will be lost when the app restarts."
    }

    func connect() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LANTERN_DOCS"] == "1" { return }
        #endif
        guard let id = selectedPrinter else { return }
        if let old = clients[id] { old.disconnect() }
        connected = false
        setSnapshot(id, connected: false)
        hasPrinterStatus = false
        lastError = nil
        liveActivity.resendTokens()
        guard !printerIP.isEmpty, !accessCode.isEmpty else { return }
        let ip = printerIP, code = accessCode, deviceSerial = serial
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let c = CocoaMQTT(clientID: "lantern-\(UUID().uuidString.prefix(8))", host: ip, port: 8883)
        c.username = "bblp"
        c.password = code
        c.enableSSL = true
        c.allowUntrustCACertificate = true  // printer presents a self-signed certificate
        c.keepAlive = 30
        c.autoReconnect = true
        c.didReceiveTrust = { _, _, completion in completion(true) }
        c.didConnectAck = { [weak self] client, ack in
            Task { @MainActor in
                guard let self else { return }
                guard self.clients[id] === c else { return }
                self.setSnapshot(id, connected: ack == .accept)
                if ack == .accept {
                    if self.selectedPrinter == id { self.lastError = nil }
                    client.subscribe(deviceSerial.isEmpty ? "device/+/report" : "device/\(deviceSerial)/report")
                    if !deviceSerial.isEmpty { self.send(PrinterCommand.pushAll(), printer: id) }
                } else {
                    self.setSnapshot(id, error: "Connection refused: check the access code")
                }
            }
        }
        c.didDisconnect = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.clients[id] === c else { return }
                self.setSnapshot(id, connected: false)
                for i in self.library.history.indices where self.library.history[i].printerID == id &&
                    self.library.history[i].started != nil && !self.library.history[i].terminal {
                    self.library.history[i].recoveryNote = "Connection lost; waiting for fresh printer status. The outcome is unknown."
                }
            }
        }
        c.didReceiveMessage = { [weak self] _, msg, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(msg.payload)) as? [String: Any] else { return }
            let topicSerial = msg.topic.split(separator: "/").dropFirst().first.map(String.init)
            Task { @MainActor in
                guard let self, self.clients[id] === c else { return }
                if deviceSerial.isEmpty, let topicSerial {
                    // Learned from the wildcard subscription; persist it and request a full status push.
                    if let i = self.printers.firstIndex(where: { $0.id == id }) { self.printers[i].serial = topicSerial }
                    if self.selectedPrinter == id { self.serial = topicSerial; UserDefaults.standard.set(topicSerial, forKey: "serial") }
                    self.persistFleet()
                    self.send(PrinterCommand.pushAll(), printer: id)
                }
                let before = self.snapshots[id]?.status.gcodeState ?? "IDLE"
                var state = self.snapshots[id]?.status ?? PrinterStatus()
                state.apply(report: obj)
                let trays = PrinterStatus.reportedTrays(obj)
                if !trays.isEmpty { self.inventory.syncDetected(trays, printer: id) }
                if let p = obj["print"] as? [String: Any], p["vt_tray"] != nil, let external = state.externalSpool {
                    self.inventory.syncDetected([external], printer: id)
                }
                self.setSnapshot(id, status: state)
                self.checkService("MQTT · \(self.printers.first { $0.id == id }?.display ?? "Printer")", success: true)
                self.syncHistory(printer: id, state: state)
                if let p = obj["print"] as? [String: Any], p["gcode_state"] is String {
                    self.reconcile(printer: id, state: state)
                }
                if let p = obj["print"] as? [String: Any], p["gcode_state"] is String {
                    if self.selectedPrinter == id { self.hasPrinterStatus = true }
                }
                self.notifyIfNeeded(from: before, to: state.gcodeState, printer: id, state: state)
                // Until the first full report the state is a placeholder that would end a push-started activity.
                if self.selectedPrinter == id, self.hasPrinterStatus, let p = self.printers.first(where: { $0.id == id }) {
                    self.liveActivity.update(state, serial: p.serial, name: p.display)
                }
                self.warnLowFilament(printer: id, state: state)
                if let profile = self.printers.first(where: { $0.id == id }), state.isPaused && state.stage == 6, !self.warnedRunout.contains(id) {
                    self.warnedRunout.insert(id)
                    self.notify("Filament ran out · \(profile.display)", "Check the AMS and printer screen before resuming.")
                } else if !state.isPaused { self.warnedRunout.remove(id) }
            }
        }
        clients[id] = c
        _ = c.connect()
    }

    func connectAll() {
        let current = selectedPrinter
        for p in printers where clients[p.id] == nil { select(p, connectNow: false); connect() }
        if let current, let p = printers.first(where: { $0.id == current }), selectedPrinter != current { select(p, connectNow: false) }
    }

    private func setSnapshot(_ id: UUID, status: PrinterStatus? = nil, connected: Bool? = nil, error: String? = nil) {
        var snapshot = snapshots[id] ?? PrinterSnapshot()
        if let status { snapshot.status = status; if status.telemetry { snapshot.received = Date() } }
        if let connected { snapshot.connected = connected }
        if let error { snapshot.error = error } else if connected == true { snapshot.error = nil }
        snapshots[id] = snapshot
        if selectedPrinter == id {
            self.status = snapshot.status; self.connected = snapshot.connected
            if connected == false { self.hasPrinterStatus = false }
            if let error { self.lastError = error } else if connected == true { self.lastError = nil }
        }
    }

    private func notify(_ title: String, _ body: String) {
        let defaults = UserDefaults.standard
        if title.contains("finished") && defaults.object(forKey: "alertsFinished") != nil && !defaults.bool(forKey: "alertsFinished") { return }
        if title.contains("failed") && defaults.object(forKey: "alertsFailed") != nil && !defaults.bool(forKey: "alertsFailed") { return }
        if title.contains("ran out") && defaults.object(forKey: "alertsRunout") != nil && !defaults.bool(forKey: "alertsRunout") { return }
        if defaults.bool(forKey: "quietHours") {
            let hour = Calendar.current.component(.hour, from: Date())
            if hour >= 22 || hour < 7 { return }
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Warn once per slot when AMS reports low filament, and when a tracked spool drops below its threshold.
    private func warnLowFilament(printer: UUID? = nil, state: PrinterStatus? = nil) {
        let printer = printer ?? selectedPrinter
        guard let printer else { return }
        let state = state ?? status
        let trays = state.lowTrays().filter(\.supportsLegacyMapping)
        let low = Set(trays.map(\.id))
        let previous = warnedLowSlots[printer] ?? []
        for t in trays where !previous.contains(t.id) {
            notify("Filament running low · \(printers.first { $0.id == printer }?.display ?? "Printer")", "AMS \(t.amsId + 1) slot \(t.trayId + 1) (\(t.type)) is at \(t.remain)%.")
        }
        warnedLowSlots[printer] = low
    }

    /// Records a submitted attempt; only confirmed progress deducts usage.
    @discardableResult
    func launch(_ record: PrintRecord, mapping: [Int], options: PrinterCommand.PrintOptions) -> Bool {
        let plate = record.plate ?? 1
        var record = record
        if record.state != nil { record.retry() }
        record.printerID = selectedPrinter
        record.uploadConfirmed = true
        record.state = .submitted
        record.sequenceID = String(Int.random(in: 100000...999999))
        record.mapping = mapping
        record.spoolIDs = mapping.map { scopedInventory.spool(inSlot: $0)?.id }
        if var preset = record.preset { preset.options = options; record.preset = preset }
        guard send(PrinterCommand.startPrint(sdPath: record.sdPath, md5: record.md5, subtask: record.title,
                                             plate: plate, amsMapping: mapping.map { $0 == PrinterCommand.externalSpool ? -1 : $0 },
                                             options: options, sequenceID: record.sequenceID ?? "0")) else { return false }
        let active = ActivePrint(title: record.title, sdPath: record.sdPath, plate: plate)
        if let id = selectedPrinter { UserDefaults.standard.set(try? JSONEncoder().encode(active), forKey: "activePrint.\(id.uuidString)") }
        library.record(record)
        if journalCaptures { captureTimeline(record.id, stage: "Start", printer: selectedPrinter) }
        for s in scopedInventory.lowSpools where s.slot != nil {
            notify("Spool running low", "\(s.name) has about \(Int(s.remainingGrams)) g left.")
        }
        return true
    }

    private func syncHistory(printer: UUID? = nil, state: PrinterStatus? = nil) {
        let printer = printer ?? selectedPrinter
        let state = state ?? status
        guard let i = library.history.firstIndex(where: { r in
            guard let rState = r.state, !r.terminal else { return false }
            guard r.printerID == printer || r.printerID == nil && printer == printers.first?.id else { return false }
            return r.title == state.jobName || (r.sequenceID == state.sequenceID && state.command == "project_file") ||
                (rState == .running || rState == .paused || rState == .preparing) && state.jobName.isEmpty
        }) else { return }
        var record = library.history[i]
        let before = record.state
        record.apply(state)
        if state.gcodeState == "RUNNING" || state.gcodeState == "PAUSE" || state.gcodeState == "PREPARE" { record.recoveryNote = nil }
        if record.started != nil { inventory.settle(&record) }
        if record.started != nil {
            let seconds = record.ended.map { Int($0.timeIntervalSince(record.started!)) } ?? 0
            record.cost = inventory.cost(grams: record.usage, spoolIDs: record.spoolIDs, fallback: costs.filamentPerKg) +
                costs.estimate(grams: 0, seconds: seconds)
        }
        if before != record.state || library.history[i] != record { library.update(record) }
        if journalCaptures, state.jobName == record.title, state.layer == 1 && state.totalLayers > 1 && state.gcodeState == "RUNNING" {
            captureTimeline(record.id, stage: "First layer", printer: printer)
        }
        if journalCaptures, before != record.state, record.state == .finished || record.state == .failed {
            captureTimeline(record.id, stage: record.state == .finished ? "Finished" : "Failed", printer: printer)
        }
        if journalCaptures { syncJournal(record.id, printer: printer) }
    }

    private func syncJournal(_ id: UUID, printer: UUID?) {
        guard let printer, let profile = printers.first(where: { $0.id == printer }), !profile.serial.isEmpty,
              let proxy = proxy(for: profile), !journalSync.contains(id), let record = library.history.first(where: { $0.id == id }) else { return }
        guard !library.history.contains(where: { $0.printerID == printer && $0.title == record.title && $0.date > record.date }) else { return }
        journalSync.insert(id)
        Task { [weak self] in
            defer { self?.journalSync.remove(id) }
            do {
                let captures = try await proxy.journal(serial: profile.serial, job: record.title)
                for capture in captures where capture.date >= record.date.timeIntervalSince1970 - 5 {
                    guard let current = self?.library.history.first(where: { $0.id == id }),
                          !current.captures.contains(where: { $0.stage == capture.stage }) else { continue }
                    let data = try await proxy.journalImage(serial: profile.serial, job: record.title, id: capture.id)
                    guard let name = try self?.saveJournalPhoto(data), let i = self?.library.history.firstIndex(where: { $0.id == id }) else { continue }
                    if self?.library.history[i].captures.contains(where: { $0.stage == capture.stage }) == false {
                        var item = PrintRecord.Capture(stage: capture.stage, photo: name)
                        item.date = Date(timeIntervalSince1970: capture.date)
                        self?.library.history[i].captures.append(item)
                    }
                }
            } catch {
                if case ProxyClient.ProxyError.http(404, _) = error { return }
                self?.checkService("Camera journal", success: false, message: error.localizedDescription)
            }
        }
    }

    private func reconcile(printer: UUID, state: PrinterStatus) {
        for i in library.history.indices where library.history[i].printerID == printer && library.history[i].started != nil && !library.history[i].terminal {
            var record = library.history[i]
            if !state.jobName.isEmpty, state.jobName != record.title {
                if state.isPrinting || state.isPaused {
                    record.recoveryNote = "A different job is now running. This print's outcome could not be confirmed."
                    record.state = .unconfirmed
                    record.ended = Date()
                }
            } else if state.jobName == record.title {
                if state.gcodeState == "FINISH" || state.gcodeState == "FAILED" { record.reconcile(state) }
                if state.gcodeState == "IDLE", record.recoveryNote != nil {
                    record.state = .unconfirmed; record.ended = Date()
                }
            }
            if record != library.history[i] { library.update(record) }
        }
    }

    func captureTimeline(_ id: UUID, stage: String, printer: UUID? = nil) {
        guard let printer = printer ?? selectedPrinter, let profile = printers.first(where: { $0.id == printer }),
              let proxy = proxy(for: profile) else { return }
        let key = "\(id):\(stage)"
        guard !captureInProgress.contains(key), let record = library.history.first(where: { $0.id == id }),
              !record.captures.contains(where: { $0.stage == stage }) else { return }
        let code = Keychain.get("accessCode.\(printer.uuidString)") ?? ""
        guard !code.isEmpty else { return }
        captureInProgress.insert(key)
        Task { [weak self] in
            defer { self?.captureInProgress.remove(key) }
            do {
                let data = try await proxy.capture(printerIP: profile.ip, accessCode: code)
                guard let name = try self?.saveJournalPhoto(data), let i = self?.library.history.firstIndex(where: { $0.id == id }) else { return }
                if self?.library.history[i].captures.contains(where: { $0.stage == stage }) == false {
                    self?.library.history[i].captures.append(.init(stage: stage, photo: name))
                }

            } catch {
                self?.checkService("Camera timeline", success: false, message: error.localizedDescription)
            }
        }
    }

    private func refreshProxyTelemetry() async {
        for printer in printers where !printer.serial.isEmpty && snapshots[printer.id]?.connected != true {
            guard let proxy = proxy(for: printer) else { continue }
            do {
                let reply = try await proxy.telemetry(serial: printer.serial)
                guard reply.received.map({ Date().timeIntervalSince1970 - $0 < 120 }) == true else { continue }
                proxyTelemetry[printer.id] = reply
                if journalCaptures, let record = library.history.first(where: { $0.printerID == printer.id && $0.title == reply.job && !$0.terminal }) {
                    syncJournal(record.id, printer: printer.id)
                }
                var status = PrinterStatus()
                status.apply(report: ["print": ["gcode_state": reply.state, "subtask_name": reply.job, "mc_percent": reply.percent]])
                reconcile(printer: printer.id, state: status)
                checkService("Proxy monitor · \(printer.display)", success: true)
            } catch { checkService("Proxy monitor · \(printer.display)", success: false, message: error.localizedDescription) }
        }
    }

    private func expireSubmissions() {
        for var record in library.history where record.state == .submitted || record.state == .accepted {
            record.timeout()
            if record.state == .unconfirmed { library.update(record) }
        }
    }

    func setUsage(_ record: PrintRecord, grams: [Double]) {
        guard record.state == .failed || record.state == .stopped || record.state == .unconfirmed, grams.count == record.filaments.count else { return }
        var record = record
        record.usageOverride = grams.map { max(0, $0) }
        inventory.settle(&record)
        library.update(record)
    }

    func mergeSpools(_ source: UUID, into target: UUID) {
        inventory.merge(source, into: target)
        for i in library.history.indices {
            if library.history[i].spoolIDs.contains(source) {
                library.history[i].spoolIDs = library.history[i].spoolIDs.map { $0 == source ? target : $0 }
            }
        }
    }

    private func notifyIfNeeded(from old: String, to new: String, printer: UUID? = nil, state: PrinterStatus? = nil) {
        guard old != new else { return }
        let state = state ?? status
        let text: (String, String)?
        switch (old, new) {
        case ("RUNNING", "FINISH"): text = ("Print finished", state.jobName)
        case (_, "FAILED"): text = ("Print failed", state.jobName)
        case ("RUNNING", "PAUSE"): text = ("Print paused", "Your printer needs attention.")
        default: text = nil
        }
        guard let (title, body) = text else { return }
        let name = printers.first { $0.id == (printer ?? selectedPrinter) }?.display ?? "Printer"
        notify("\(title) · \(name)", body)
    }

    @discardableResult
    func send(_ message: [String: Any], printer: UUID? = nil) -> Bool {
        let id = printer ?? selectedPrinter
        guard let id, let profile = printers.first(where: { $0.id == id }) else { return false }
        let data = PrinterCommand.data(message)
        guard snapshots[id]?.connected == true, let mqtt = clients[id], !profile.serial.isEmpty else {
            lastError = "Printer is disconnected or its serial number is unknown. Reconnect before sending commands."
            return false
        }
        guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else {
            lastError = "Unable to encode printer command."
            return false
        }
        mqtt.publish("device/\(profile.serial)/request", withString: s, qos: .qos1)
        return true
    }
}

enum Keychain {
    @discardableResult
    static func set(_ key: String, _ value: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return true }
        return SecItemAdd(q.merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
