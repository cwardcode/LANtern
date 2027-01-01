import CocoaMQTT
import CryptoKit
import Foundation
import LANternKit
import Security
import UserNotifications
import UniformTypeIdentifiers
import UIKit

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
    @Published var heartbeat = Date()
    @Published var savedFilters: [HistoryFilter] = [] { didSet { persist(JSONFile<[HistoryFilter]>(Self.docs.appendingPathComponent("saved-filters.json")), savedFilters) } }
    @Published var timeline: [PrinterEvent] = [] { didSet { persist(JSONFile<[PrinterEvent]>(Self.docs.appendingPathComponent("timeline.json")), timeline) } }
    @Published var amsReadings: [AMSReading] = [] { didSet { persist(JSONFile<[AMSReading]>(Self.docs.appendingPathComponent("ams-readings.json")), amsReadings) } }
    @Published var dashboard: [UUID: [DashboardCard]] = [:] { didSet { persist(JSONFile<[UUID: [DashboardCard]]>(Self.docs.appendingPathComponent("dashboard.json")), dashboard) } }
    @Published var bundles: [ModelBundle] = [] { didSet { persist(JSONFile<[ModelBundle]>(Self.docs.appendingPathComponent("bundles.json")), bundles) } }
    @Published var knowledge: [KnowledgeEntry] = [] { didSet { persist(JSONFile<[KnowledgeEntry]>(Self.docs.appendingPathComponent("knowledge.json")), knowledge) } }
    @Published var help: [HelpPage] = [] { didSet { persist(JSONFile<[HelpPage]>(Self.docs.appendingPathComponent("help.json")), help) } }
    private var lastConnectAttempt: Date?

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
    @Published var library = Library() { didSet { persist(libraryFile, library) } }
    @Published var inventory = Inventory() { didSet { persist(inventoryFile, inventory) } }
    @Published var presets: [PrintPreset] = [] { didSet { persist(presetsFile, presets) } }
    private var downloadFile: URL { Self.docs.appendingPathComponent("downloads.json") }
    @Published var downloads: [ModelDownloadItem] = [] { didSet { persist(JSONFile<[ModelDownloadItem]>(downloadFile), downloads) } }
    @Published var autoSaveDownloads = UserDefaults.standard.object(forKey: "autoSaveDownloads") == nil ? true : UserDefaults.standard.bool(forKey: "autoSaveDownloads") {
        didSet { UserDefaults.standard.set(autoSaveDownloads, forKey: "autoSaveDownloads") }
    }
    @Published var lastSlice: SliceJob?
    @Published var printers: [PrinterProfile] = [] { didSet { persistFleet() } }
    @Published var selectedPrinter: UUID?
    @Published var snapshots: [UUID: PrinterSnapshot] = [:]
    @Published var queue: [QueueItem] = []
    @Published var models: [LocalModel] = []
    @Published var maintenance: [Maintenance] = []
    @Published var costs = CostSettings()
    @Published var alertSettings: [UUID: AlertSettings] = [:] { didSet { persist(JSONFile<[UUID: AlertSettings]>(Self.docs.appendingPathComponent("alerts.json")), alertSettings) } }
    @Published var sensors: [UUID: SensorSettings] = [:] { didSet {
        var safe = sensors
        for id in safe.keys { safe[id]?.token = "" }
        persist(JSONFile<[UUID: SensorSettings]>(Self.docs.appendingPathComponent("sensors.json")), safe)
    } }
    @Published var sensorReadings: [UUID: SensorReading] = [:]
    @Published var revisions: [ModelRevision] = [] { didSet { persist(JSONFile<[ModelRevision]>(Self.docs.appendingPathComponent("revisions.json")), revisions) } }
    @Published var customFilaments: [CustomFilament] = [] { didSet { persist(JSONFile<[CustomFilament]>(Self.docs.appendingPathComponent("custom-filaments.json")), customFilaments) } }
    @Published var calibrations: [CalibrationEntry] = [] { didSet { persist(JSONFile<[CalibrationEntry]>(Self.docs.appendingPathComponent("calibrations.json")), calibrations) } }
    @Published var hmsHistory: [HMSRecord] = [] { didSet { persist(JSONFile<[HMSRecord]>(Self.docs.appendingPathComponent("hms-history.json")), hmsHistory) } }
    @Published var searchCache: [SearchCache] = [] { didSet { persist(JSONFile<[SearchCache]>(Self.docs.appendingPathComponent("search-cache.json")), searchCache) } }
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
    private var discovered: [UUID: String] = [:]
    private var mqttPackets: [UUID: [Int: UUID]] = [:]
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

    private func read<T: Codable>(_ file: JSONFile<T>, _ value: T) -> T {
        do { return try file.loadChecked(default: value) }
        catch { saveError = "Could not load \(file.url.lastPathComponent): \(error.localizedDescription). A corrupt copy was preserved."; return value }
    }

    private func persist<T: Codable>(_ file: JSONFile<T>, _ value: T) {
        do { try file.saveChecked(value) }
        catch { saveError = "Could not save \(file.url.lastPathComponent): \(error.localizedDescription)" }
    }

    var activePrinter: PrinterProfile? { printers.first { $0.id == selectedPrinter } }
    var history: [PrintRecord] { library.history.filter { $0.printerID == selectedPrinter || $0.printerID == nil && selectedPrinter == printers.first?.id } }
    var activeQueue: [QueueItem] { queue.filter { $0.printerID == selectedPrinter } }

    func qualityHistory(for title: String, model: String? = nil) -> [PrintRecord] {
        history.filter { $0.quality != nil && (model != nil && $0.modelID == model || $0.title == title) }
    }

    func modelHistory(_ model: LocalModel) -> [PrintRecord] {
        ModelWorkflow.history(model, records: history)
    }

    func knownGood(_ model: LocalModel) -> PrintRecord? {
        ModelWorkflow.knownGood(model, records: history, baseline: bundle(model).baseline)
    }

    var pendingFirstLayer: PrintRecord? {
        history.first { $0.started != nil && $0.firstLayerPrompted && $0.firstLayerReview == nil &&
            (!$0.terminal || $0.ended.map { Date().timeIntervalSince($0) < 3600 } == true) }
    }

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

    func event(_ printer: UUID, _ title: String, _ detail: String = "") {
        timeline.insert(PrinterEvent(printer: printer, title: title, detail: detail), at: 0)
        if timeline.count > 500 { timeline.removeLast(timeline.count - 500) }
    }

    func setBaseline(_ record: PrintRecord) {
        guard record.state == .finished else { return }
        guard let modelID = record.modelID else {
            var entry = bundles.first { $0.title == record.title } ?? ModelBundle(model: UUID())
            entry.title = record.title; entry.baseline = record.id
            if let i = bundles.firstIndex(where: { $0.id == entry.id }) { bundles[i] = entry } else { bundles.append(entry) }
            return
        }
        if let model = models.first(where: { modelID == "local:\($0.id.uuidString)" }) {
            var bundle = bundle(model); bundle.baseline = record.id; saveBundle(bundle)
        } else {
            var entry = bundles.first { $0.marketplace == modelID } ?? ModelBundle(model: UUID())
            entry.marketplace = modelID; entry.baseline = record.id
            if let i = bundles.firstIndex(where: { $0.id == entry.id }) { bundles[i] = entry } else { bundles.append(entry) }
        }
    }

    func baseline(for record: PrintRecord) -> PrintRecord? {
        let bundle = record.modelID.flatMap { model in bundles.first { $0.marketplace == model || "local:\($0.model.uuidString)" == model } } ??
            bundles.first { $0.title == record.title }
        return bundle?.baseline.flatMap { id in library.history.first { $0.id == id } }
    }

    func bundle(for record: PrintRecord) -> ModelBundle? {
        record.modelID.flatMap { model in bundles.first { $0.marketplace == model || "local:\($0.model.uuidString)" == model } } ??
            bundles.first { $0.title == record.title }
    }

    func saveRecipe(_ record: PrintRecord, recipe: String) {
        var entry = bundle(for: record) ?? ModelBundle(model: record.modelID.flatMap { id in
            models.first { "local:\($0.id.uuidString)" == id }?.id
        } ?? UUID())
        entry.recipe = recipe
        if let model = record.modelID, !model.hasPrefix("local:") { entry.marketplace = model }
        entry.title = record.title
        saveBundle(entry)
    }

    func recordAMS(_ printer: UUID, _ report: [String: Any]) {
        guard let root = (report["print"] as? [String: Any])?["ams"] as? [String: Any],
              let units = root["ams"] as? [[String: Any]] else { return }
        for unit in units {
            guard let id = PrinterStatus.int(unit["id"]), let raw = unit["humidity_raw"] ?? unit["humidity"] else { continue }
            let humidity = PrinterStatus.int(raw)
            let temp = PrinterStatus.double(unit["temp"])
            if let last = amsReadings.first(where: { $0.printer == printer && $0.unit == id }),
               Date().timeIntervalSince(last.date) < 60 { continue }
            amsReadings.insert(AMSReading(printer: printer, unit: id, humidity: humidity, temperature: temp), at: 0)
        }
        if amsReadings.count > 2000 { amsReadings.removeLast(amsReadings.count - 2000) }
    }

    var dashboardCards: [DashboardCard] { selectedPrinter.flatMap { dashboard[$0] } ?? DashboardCard.defaults }

    func bundle(_ model: LocalModel) -> ModelBundle {
        bundles.first { $0.model == model.id } ?? ModelBundle(model: model.id)
    }

    func saveBundle(_ bundle: ModelBundle) {
        if let i = bundles.firstIndex(where: { $0.model == bundle.model }) { bundles[i] = bundle }
        else { bundles.append(bundle) }
    }
    var scopedInventory: Inventory {
        var scoped = inventory
        scoped.spools = scoped.spools.filter { !$0.archived && ($0.printerID == selectedPrinter || $0.printerID == nil && selectedPrinter == printers.first?.id) }
        return scoped
    }

    init() {
        library = read(libraryFile, Library())
        inventory = read(inventoryFile, Inventory())
        presets = read(presetsFile, [])
        printers = read(JSONFile<[PrinterProfile]>(fleetFile), [])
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
        queue = read(JSONFile<[QueueItem]>(queueFile), [])
        models = read(JSONFile<[LocalModel]>(modelFile), [])
        maintenance = read(JSONFile<[Maintenance]>(maintenanceFile), [])
        costs = read(JSONFile<CostSettings>(costsFile), CostSettings())
        alertSettings = read(JSONFile<[UUID: AlertSettings]>(Self.docs.appendingPathComponent("alerts.json")), [:])
        sensors = read(JSONFile<[UUID: SensorSettings]>(Self.docs.appendingPathComponent("sensors.json")), [:])
        revisions = read(JSONFile<[ModelRevision]>(Self.docs.appendingPathComponent("revisions.json")), [])
        customFilaments = read(JSONFile<[CustomFilament]>(Self.docs.appendingPathComponent("custom-filaments.json")), [])
        calibrations = read(JSONFile<[CalibrationEntry]>(Self.docs.appendingPathComponent("calibrations.json")), [])
        hmsHistory = read(JSONFile<[HMSRecord]>(Self.docs.appendingPathComponent("hms-history.json")), [])
        searchCache = read(JSONFile<[SearchCache]>(Self.docs.appendingPathComponent("search-cache.json")), [])
        savedFilters = read(JSONFile<[HistoryFilter]>(Self.docs.appendingPathComponent("saved-filters.json")), [])
        timeline = read(JSONFile<[PrinterEvent]>(Self.docs.appendingPathComponent("timeline.json")), [])
        amsReadings = read(JSONFile<[AMSReading]>(Self.docs.appendingPathComponent("ams-readings.json")), [])
        dashboard = read(JSONFile<[UUID: [DashboardCard]]>(Self.docs.appendingPathComponent("dashboard.json")), [:])
        bundles = read(JSONFile<[ModelBundle]>(Self.docs.appendingPathComponent("bundles.json")), [])
        knowledge = read(JSONFile<[KnowledgeEntry]>(Self.docs.appendingPathComponent("knowledge.json")), [])
        help = read(JSONFile<[HelpPage]>(Self.docs.appendingPathComponent("help.json")), [])
        downloads = read(JSONFile<[ModelDownloadItem]>(downloadFile), [])
        for i in downloads.indices where downloads[i].state == .downloading {
            downloads[i].state = .failed
            downloads[i].error = "The app closed before this download finished."
        }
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
        _ = WatchBridge.shared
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
            var interrupted = PrintRecord(title: "Cable clips", source: "import", sdPath: "demo.gcode.3mf", md5: "demo")
            interrupted.printerID = p.id; interrupted.state = .unconfirmed; interrupted.started = Date().addingTimeInterval(-1200)
            interrupted.progress = 42; interrupted.lastLayer = 84; interrupted.lastTotalLayers = 200
            interrupted.recoveryNote = "Connection lost; waiting for fresh printer status. The outcome is unknown."
            library.history = [interrupted]
            var active = ModelDownloadItem(name: "organizer.stl", title: "Desk organizer", url: "https://www.printables.com", modelID: nil)
            active.progress = 0.62; active.bytes = 620_000; active.expected = 1_000_000
            var complete = ModelDownloadItem(name: "clips.3mf", title: "Cable clips", url: "https://www.printables.com", modelID: nil)
            complete.state = .complete; complete.progress = 1; complete.savedModel = models[1].id
            var failed = ModelDownloadItem(name: "case.zip", title: "Project case", url: "https://www.printables.com", modelID: nil)
            failed.state = .failed; failed.error = "The connection was interrupted."
            downloads = [active, complete, failed]
        }
        #endif
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.heartbeat = Date()
                self?.expireSubmissions()
                if let self, !self.connected, !self.printerIP.isEmpty, !self.accessCode.isEmpty,
                   self.lastConnectAttempt.map({ Date().timeIntervalSince($0) >= 30 }) ?? true {
                    self.connect()
                }
                if let self { await self.refreshProxyTelemetry() }
                if let self, let id = self.selectedPrinter, self.sensors[id] != nil { await self.refreshSensor() }
                if self?.journalCaptures == true, let id = self?.selectedPrinter,
                   let record = self?.history.first(where: { $0.printerID == id && $0.started != nil && Date().timeIntervalSince($0.date) < 7200 }) {
                    self?.syncJournal(record.id, printer: id)
                }
            }
        }
    }

        func persistFleet() {
            persist(JSONFile<[PrinterProfile]>(fleetFile), printers)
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

        func saveQueue() { persist(JSONFile<[QueueItem]>(queueFile), queue) }
        func saveModels() { persist(JSONFile<[LocalModel]>(modelFile), models) }
        func saveMaintenance() { persist(JSONFile<[Maintenance]>(maintenanceFile), maintenance) }
        func saveCosts() { persist(JSONFile<CostSettings>(costsFile), costs) }

        func backup(includeFiles: Bool = true) throws -> Data {
            var safe = printers
            for i in safe.indices { safe[i].proxyURL = LANternBackup.sanitizedURL(safe[i].proxyURL) }
            let files = try includeFiles ? models.map { LANternBackup.ModelFile(name: $0.file, data: try Data(contentsOf: modelURL($0))) } : []
            var data = LANternBackup(printers: safe, selectedPrinter: selectedPrinter, presets: presets, queue: queue,
                                     models: includeFiles ? models : [], files: files, maintenance: maintenance, costs: costs, inventory: inventory)
            data.library = library
            let names = Set(library.history.flatMap(\.photos) + library.history.flatMap { $0.captures.map(\.photo) })
            data.photos = try names.compactMap { name in
                guard let url = journalPhoto(name), FileManager.default.fileExists(atPath: url.path) else { return nil }
                return LANternBackup.ModelFile(name: name, data: try Data(contentsOf: url))
            }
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
            let photoTemp = temp.appendingPathComponent("journal")
            try FileManager.default.createDirectory(at: photoTemp, withIntermediateDirectories: true)
            for file in backup.photos { try file.data.write(to: photoTemp.appendingPathComponent(file.name), options: .atomic) }
            for c in clients.values { c.disconnect() }
            clients.removeAll(); snapshots.removeAll()
            try FileManager.default.createDirectory(at: localModelsDir, withIntermediateDirectories: true)
            for file in backup.files {
                let dest = localModelsDir.appendingPathComponent(file.name)
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: temp.appendingPathComponent(file.name), to: dest)
            }
            let journal = Self.docs.appendingPathComponent("journal")
            try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
            for file in backup.photos {
                let dest = journal.appendingPathComponent(file.name)
                if !FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.copyItem(at: photoTemp.appendingPathComponent(file.name), to: dest) }
            }
            try libraryFile.recover(backup.library); try inventoryFile.recover(backup.inventory); try presetsFile.recover(backup.presets)
            try JSONFile<[PrinterProfile]>(fleetFile).recover(backup.printers)
            try JSONFile<[QueueItem]>(queueFile).recover(backup.queue); try JSONFile<[LocalModel]>(modelFile).recover(backup.models)
            try JSONFile<[Maintenance]>(maintenanceFile).recover(backup.maintenance); try JSONFile<CostSettings>(costsFile).recover(backup.costs)
            library = backup.library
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

        @discardableResult
        func addModel(_ url: URL, name: String) throws -> LocalModel {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let ext = url.pathExtension.isEmpty ? "3mf" : url.pathExtension
            let file = "\(id.uuidString).\(ext)"
            try FileManager.default.copyItem(at: url, to: localModelsDir.appendingPathComponent(file))
            let model = LocalModel(name: name, file: file)
            models.insert(model, at: 0); saveModels()
            return model
        }

        func modelURL(_ model: LocalModel) -> URL { localModelsDir.appendingPathComponent(model.file) }

    func beginDownload(_ name: String, url: URL, model: ModelSummary?, retry: UUID? = nil) -> UUID {
        if let retry, let i = downloads.firstIndex(where: { $0.id == retry }) {
            downloads[i].state = .downloading; downloads[i].error = nil; downloads[i].progress = nil
            return retry
        }
        let item = ModelDownloadItem(name: name, title: model?.title ?? name, url: url.absoluteString, modelID: model?.marketplaceIdentity)
        downloads.insert(item, at: 0)
        if downloads.count > 100 { downloads.removeLast(downloads.count - 100) }
        return item.id
    }

    func downloadURL(_ item: ModelDownloadItem) -> URL? {
        guard let name = item.name.split(separator: "/").last, !name.isEmpty else { return nil }
        return Self.docs.appendingPathComponent("downloads").appendingPathComponent(item.id.uuidString).appendingPathComponent(String(name))
    }

    func resumeURL(_ id: UUID) -> URL {
        Self.docs.appendingPathComponent("downloads").appendingPathComponent(id.uuidString).appendingPathComponent("resume.data")
    }

    func updateDownload(_ id: UUID, progress: Double?, bytes: Int64, total: Int64) {
        guard let i = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[i].progress = progress; downloads[i].bytes = bytes; downloads[i].expected = total
    }

    func finishDownload(_ id: UUID, temporary: URL) throws -> URL {
        guard let i = downloads.firstIndex(where: { $0.id == id }), let destination = downloadURL(downloads[i]) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: temporary, to: destination)
        downloads[i].state = .complete; downloads[i].progress = 1; downloads[i].error = nil; downloads[i].canResume = false
        if autoSaveDownloads {
            do { try saveDownloadToLibrary(id) }
            catch { saveError = "Download saved, but it could not be added to the library: \(error.localizedDescription)" }
        }
        return destination
    }

    func failDownload(_ id: UUID, message: String, resume: Data? = nil, cancelled: Bool = false) {
        guard let i = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[i].state = cancelled ? .cancelled : .failed
        downloads[i].error = message
        if let resume {
            do {
                let url = resumeURL(id)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try resume.write(to: url, options: .atomic)
                downloads[i].canResume = true
            } catch { downloads[i].error = "\(message) Resume data could not be saved: \(error.localizedDescription)" }
        }
    }

    func saveDownloadToLibrary(_ id: UUID) throws {
        guard let i = downloads.firstIndex(where: { $0.id == id }), let url = downloadURL(downloads[i]) else { return }
        if let saved = downloads[i].savedModel, models.contains(where: { $0.id == saved }) { return }
        let model = try addModel(url, name: downloads[i].title)
        do { try JSONFile<[LocalModel]>(modelFile).saveChecked(models) }
        catch { models.removeAll { $0.id == model.id }; throw error }
        downloads[i].savedModel = model.id
    }

    func saveRevision(_ model: LocalModel, data: Data, name: String) throws {
        let dir = Self.docs.appendingPathComponent("revisions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let revision = ModelRevision(model: model.id, name: name, file: "\(UUID().uuidString).3mf")
        try data.write(to: dir.appendingPathComponent(revision.file), options: .atomic)
        revisions.insert(revision, at: 0)
    }

    func trackHMS(_ printer: UUID, _ entries: [HMSEntry]) {
        for entry in entries {
            if let i = hmsHistory.firstIndex(where: { $0.printer == printer && $0.attr == entry.attr && $0.code == entry.code }) {
                if hmsHistory[i].cleared != nil { hmsHistory[i].occurrences += 1; hmsHistory[i].cleared = nil }
                hmsHistory[i].last = Date()
            } else { hmsHistory.insert(HMSRecord(printer: printer, attr: entry.attr, code: entry.code), at: 0) }
        }
        for i in hmsHistory.indices where hmsHistory[i].printer == printer && hmsHistory[i].cleared == nil &&
            !entries.contains(where: { $0.attr == hmsHistory[i].attr && $0.code == hmsHistory[i].code }) {
            hmsHistory[i].cleared = Date()
        }
    }

    func recordCalibration(_ name: String, result: String, notes: String = "") {
        guard let printer = selectedPrinter else { return }
        var entry = CalibrationEntry(printer: printer, name: name, result: result); entry.notes = notes
        calibrations.insert(entry, at: 0)
    }

    func cacheSearch(_ query: String, _ sort: String, _ nsfw: Bool, _ models: [ModelSummary]) {
        guard !models.isEmpty else { return }
        let key = SearchCache.key(query, sort, nsfw)
        searchCache.removeAll { $0.key == key }
        searchCache.insert(SearchCache(key: key, models: models), at: 0)
        if searchCache.count > 20 { searchCache.removeLast(searchCache.count - 20) }
        for model in models.prefix(30) { cacheThumbnail(model) }
    }

    func cachedSearch(_ query: String, _ sort: String, _ nsfw: Bool) -> SearchCache? {
        let key = SearchCache.key(query, sort, nsfw)
        if let exact = searchCache.first(where: { $0.key == key && Date().timeIntervalSince($0.date) < 604800 }) { return exact }
        guard !query.isEmpty else { return nil }
        let models = searchCache.filter { Date().timeIntervalSince($0.date) < 604800 }.flatMap(\.models)
            .filter { ($0.title + " " + ($0.author ?? "")).localizedCaseInsensitiveContains(query) && (nsfw || !$0.nsfw) }
        var seen = Set<String>(); let unique = models.filter { seen.insert($0.marketplaceIdentity).inserted }
        return unique.isEmpty ? nil : SearchCache(key: key, models: unique)
    }

    private func thumbnailURL(_ model: ModelSummary) -> URL {
        let hash = SHA256.hash(data: Data(model.marketplaceIdentity.utf8)).map { String(format: "%02x", $0) }.joined()
        return Self.docs.appendingPathComponent("search-thumbnails").appendingPathComponent(hash)
    }

    func cachedThumbnail(_ model: ModelSummary) -> Data? { try? Data(contentsOf: thumbnailURL(model)) }

    private func cacheThumbnail(_ model: ModelSummary) {
        guard let raw = model.thumbnail, let url = URL(string: raw), ["http","https"].contains(url.scheme?.lowercased() ?? ""),
              cachedThumbnail(model) == nil else { return }
        Task {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count <= 2_000_000 else { return }
            let dir = Self.docs.appendingPathComponent("search-thumbnails")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = thumbnailURL(model)
            try? data.write(to: target, options: .atomic)
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]),
               files.count > 100 {
                let old = files.sorted {
                    let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return a < b
                }
                for file in old.prefix(files.count - 100) { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    func importSharedFiles() {
        if let pasteboard = UIPasteboard(name: UIPasteboard.Name("com.cwardcode.lantern.import"), create: false) {
            for item in pasteboard.items {
                guard let data = item[UTType.data.identifier] as? Data,
                      let name = item[UTType.plainText.identifier] as? String ?? (item[UTType.plainText.identifier] as? Data).flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do { try data.write(to: temp); try addModel(temp, name: name); try FileManager.default.removeItem(at: temp) }
                catch { saveError = "Shared model import failed: \(error.localizedDescription)" }
            }
            pasteboard.items = []
        }
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.cwardcode.lantern")?.appendingPathComponent("shared-imports"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files {
            do { try addModel(file, name: file.lastPathComponent); try FileManager.default.removeItem(at: file) }
            catch { saveError = "Shared model import failed: \(error.localizedDescription)" }
        }
    }

    func revisionURL(_ revision: ModelRevision) -> URL {
        Self.docs.appendingPathComponent("revisions").appendingPathComponent(revision.file)
    }

    func refreshSensor() async {
        guard let id = selectedPrinter, let setting = sensors[id], let url = URL(string: setting.url), !setting.url.isEmpty else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        let token = Keychain.get("sensorToken.\(id.uuidString)") ?? setting.token
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let attrs = object["attributes"] as? [String: Any] ?? object
            func value(_ key: String) -> Double? {
                let raw = attrs[key] ?? object[key]
                if let n = raw as? Double { return n }
                if let n = raw as? Int { return Double(n) }
                return (raw as? String).flatMap(Double.init)
            }
            sensorReadings[id] = SensorReading(temperature: value(setting.temperature), humidity: value(setting.humidity))
            checkService("Room sensor", success: true)
        } catch { checkService("Room sensor", success: false, message: error.localizedDescription) }
    }

    func removeDownload(_ id: UUID) throws {
        guard let item = downloads.first(where: { $0.id == id }), item.state != .downloading else { return }
        let dir = Self.docs.appendingPathComponent("downloads").appendingPathComponent(id.uuidString)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        downloads.removeAll { $0.id == id }
    }

    var recoveryRecord: PrintRecord? {
        history.first { ($0.started != nil || $0.state == .unconfirmed && $0.requestSent) && (!$0.terminal || $0.state == .failed) &&
            ($0.recoveryNote != nil || $0.state == .unconfirmed || $0.state == .paused || $0.state == .failed) }
    }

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
        lastConnectAttempt = Date()
        if let old = clients[id] { old.disconnect() }
        discovered[id] = nil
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
        c.didReceiveTrust = { [weak self] _, trust, completion in
            switch Keychain.pin(ip, trust) {
            case .accepted: completion(true)
            case .changed:
                completion(false)
                Task { @MainActor in self?.setSnapshot(id, error: "Printer certificate changed. Verify the printer before resetting its pin in Settings.") }
            case .unavailable:
                completion(false)
                Task { @MainActor in self?.setSnapshot(id, error: "Could not verify or save the printer certificate.") }
            }
        }
        c.didConnectAck = { [weak self] client, ack in
            Task { @MainActor in
                guard let self else { return }
                guard self.clients[id] === c else { return }
                self.setSnapshot(id, connected: ack == .accept)
                self.event(id, ack == .accept ? "MQTT connected" : "MQTT refused")
                if ack == .accept {
                    if self.selectedPrinter == id { self.lastError = nil }
                    let known = self.printers.first(where: { $0.id == id })?.serial ?? deviceSerial
                    client.subscribe(known.isEmpty ? "device/+/report" : "device/\(known)/report")
                    if !known.isEmpty { self.send(PrinterCommand.pushAll(), printer: id) }
                } else {
                    self.setSnapshot(id, error: "Connection refused: check the access code")
                }
            }
        }
        c.didDisconnect = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.clients[id] === c else { return }
                self.setSnapshot(id, connected: false)
                self.event(id, "MQTT disconnected")
                for i in self.library.history.indices where self.library.history[i].printerID == id &&
                    self.library.history[i].started != nil && !self.library.history[i].terminal {
                    self.library.history[i].recoveryNote = "Connection lost; waiting for fresh printer status. The outcome is unknown."
                }
            }
        }
        c.didPublishAck = { [weak self] _, packet in
            Task { @MainActor in
                guard let self, let record = self.mqttPackets[id]?[Int(packet)],
                      let index = self.library.history.firstIndex(where: { $0.id == record }) else { return }
                self.library.history[index].brokerAcknowledged = true
                self.mqttPackets[id]?[Int(packet)] = nil
            }
        }
        c.didReceiveMessage = { [weak self] _, msg, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(msg.payload)) as? [String: Any] else { return }
            let topicSerial = PrinterTopic.serial(msg.topic)
            Task { @MainActor in
                guard let self, self.clients[id] === c else { return }
                guard let topicSerial else { return }
                let known = self.printers.first(where: { $0.id == id })?.serial ?? ""
                if !known.isEmpty, topicSerial != known { return }
                if let discovered = self.discovered[id], topicSerial != discovered { return }
                if known.isEmpty, self.discovered[id] == nil {
                    self.discovered[id] = topicSerial
                    if let i = self.printers.firstIndex(where: { $0.id == id }) { self.printers[i].serial = topicSerial }
                    if self.selectedPrinter == id { self.serial = topicSerial; UserDefaults.standard.set(topicSerial, forKey: "serial") }
                    self.persistFleet()
                    c.unsubscribe("device/+/report")
                    c.subscribe("device/\(topicSerial)/report")
                    self.send(PrinterCommand.pushAll(), printer: id)
                }
                let before = self.snapshots[id]?.status.gcodeState ?? "IDLE"
                var state = self.snapshots[id]?.status ?? PrinterStatus()
                state.apply(report: obj)
                if state.stateReported && before != state.gcodeState { self.event(id, "Printer: \(state.gcodeState)", state.jobName) }
                self.recordAMS(id, obj)
                if let p = obj["print"] as? [String: Any], p["hms"] is [Any] {
                    for entry in state.hms where !self.hmsHistory.contains(where: { $0.printer == id && $0.attr == entry.attr && $0.code == entry.code && $0.cleared == nil }) {
                        self.event(id, "HMS alert", String(format: "%08X_%08X", entry.attr, entry.code))
                    }
                    self.trackHMS(id, state.hms)
                }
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
                    self.notify("Filament ran out · \(profile.display)", "Check the AMS and printer screen before resuming.", printer: id)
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
        if let status, selectedPrinter == id { WatchBridge.shared.send(name: activePrinter?.display ?? "Printer", state: status.gcodeState, percent: status.percent) }
        if let connected { snapshot.connected = connected }
        if let error { snapshot.error = error } else if connected == true { snapshot.error = nil }
        snapshots[id] = snapshot
        if selectedPrinter == id {
            self.status = snapshot.status; self.connected = snapshot.connected
            if connected == false { self.hasPrinterStatus = false }
            if let error { self.lastError = error } else if connected == true { self.lastError = nil }
        }
    }

    private func notify(_ title: String, _ body: String, printer: UUID? = nil) {
        let defaults = UserDefaults.standard
        let id = printer ?? selectedPrinter
        let settings = id.flatMap { alertSettings[$0] }
        if title.contains("finished") && !(settings?.finished ?? (defaults.object(forKey: "alertsFinished") == nil || defaults.bool(forKey: "alertsFinished"))) { return }
        if title.contains("failed") && !(settings?.failed ?? (defaults.object(forKey: "alertsFailed") == nil || defaults.bool(forKey: "alertsFailed"))) { return }
        if title.contains("ran out") && !(settings?.runout ?? (defaults.object(forKey: "alertsRunout") == nil || defaults.bool(forKey: "alertsRunout"))) { return }
        if title.contains("First layer") && !(settings?.firstLayer ?? (defaults.object(forKey: "alertsFirstLayer") == nil || defaults.bool(forKey: "alertsFirstLayer"))) { return }
        if settings?.quiet ?? defaults.bool(forKey: "quietHours") {
            let hour = Calendar.current.component(.hour, from: Date())
            if hour >= 22 || hour < 7 { return }
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        if let minutes = settings?.escalationMinutes, minutes > 0, title.contains("failed") || title.contains("paused"), let id {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard let self, let state = self.snapshots[id]?.status.gcodeState, state == "FAILED" || state == "PAUSE" else { return }
                let again = UNMutableNotificationContent(); again.title = "Still needs attention"; again.body = title
                again.sound = .default
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: again, trigger: nil))
            }
        }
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
            notify("Filament running low · \(printers.first { $0.id == printer }?.display ?? "Printer")", "AMS \(t.amsId + 1) slot \(t.trayId + 1) (\(t.type)) is at \(t.remain)%.", printer: printer)
        }
        warnedLowSlots[printer] = low
    }

    /// Records a submitted attempt; only confirmed progress deducts usage.
    @discardableResult
    func launch(_ record: PrintRecord, mapping: [Int], options: PrinterCommand.PrintOptions) -> Bool {
        guard let id = selectedPrinter, snapshots[id]?.connected == true, snapshots[id]?.fresh == true else {
            lastError = "Wait for fresh printer status before starting."; return false
        }
        let plate = record.plate ?? 1
        var record = record
        record.printerID = selectedPrinter
        if let existing = library.history.first(where: { $0.sameAttempt(as: record) && [.submitted, .accepted, .unconfirmed].contains($0.state) }) {
            if !existing.requestSent || (existing.state == .unconfirmed && existing.lastSent.map { Date().timeIntervalSince($0) >= 30 } == true) {
                record = existing
            } else { lastError = "This request is already pending. Check printer status before retrying."; return false }
        } else if record.state != nil { record.retry() }
        record.printerID = selectedPrinter
        record.uploadConfirmed = true
        record.state = .submitted
        record.sequenceID = record.sequenceID ?? String(Int.random(in: 100000...999999))
        record.mapping = mapping
        record.spoolIDs = mapping.map { scopedInventory.spool(inSlot: $0)?.id }
        if var preset = record.preset { preset.options = options; record.preset = preset }
        record.requestSent = false
        record.brokerAcknowledged = false
        library.record(record)
        guard let packet = publish(PrinterCommand.startPrint(sdPath: record.sdPath, md5: record.md5, subtask: record.title,
                                             plate: plate, amsMapping: mapping.map { $0 == PrinterCommand.externalSpool ? -1 : $0 },
                                             options: options, sequenceID: record.sequenceID ?? "0"), printer: selectedPrinter) else { return false }
        record.requestSent = true; record.lastSent = Date()
        library.record(record)
        if let printer = selectedPrinter { mqttPackets[printer, default: [:]][packet] = record.id }
        let active = ActivePrint(title: record.title, sdPath: record.sdPath, plate: plate)
        if let id = selectedPrinter { UserDefaults.standard.set(try? JSONEncoder().encode(active), forKey: "activePrint.\(id.uuidString)") }
        if journalCaptures { captureTimeline(record.id, stage: "Start", printer: selectedPrinter) }
        for s in scopedInventory.lowSpools where s.slot != nil {
            notify("Spool running low", "\(s.name) has about \(Int(s.remainingGrams)) g left.", printer: selectedPrinter)
        }
        return true
    }

    private func syncHistory(printer: UUID? = nil, state: PrinterStatus? = nil) {
        let printer = printer ?? selectedPrinter
        let state = state ?? status
        guard let i = library.history.firstIndex(where: { r in
            guard let rState = r.state, !r.terminal else { return false }
            guard r.printerID == printer || r.printerID == nil && printer == printers.first?.id else { return false }
            return (r.sequenceID != nil && r.sequenceID == state.sequenceID && state.command == "project_file") ||
                (r.title == state.jobName && (rState == .accepted || rState == .running || rState == .paused || rState == .preparing)) ||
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
        if journalCaptures, state.jobName == record.title, state.layer == 1 && state.gcodeState == "RUNNING" {
            captureTimeline(record.id, stage: "First layer", printer: printer)
        }
        if state.jobName == record.title, state.layer == 1, state.gcodeState == "RUNNING",
           record.started != nil, record.firstLayerReview == nil, !record.firstLayerPrompted {
            record.firstLayerPrompted = true
            library.update(record)
            notify("First layer ready · \(printers.first { $0.id == printer }?.display ?? "Printer")",
                   "\(record.title): open LANtern to review the camera. No printer command is sent.", printer: printer)
            if journalCaptures { captureTimeline(record.id, stage: "First layer", printer: printer) }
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
        notify("\(title) · \(name)", body, printer: printer)
    }

    @discardableResult
    func send(_ message: [String: Any], printer: UUID? = nil) -> Bool {
        publish(message, printer: printer) != nil
    }

    private func publish(_ message: [String: Any], printer: UUID? = nil) -> Int? {
        let id = printer ?? selectedPrinter
        guard let id, let profile = printers.first(where: { $0.id == id }) else { return nil }
        let data = PrinterCommand.data(message)
        guard snapshots[id]?.connected == true, let mqtt = clients[id], !profile.serial.isEmpty else {
            lastError = "Printer is disconnected or its serial number is unknown. Reconnect before sending commands."
            return nil
        }
        guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else {
            lastError = "Unable to encode printer command."
            return nil
        }
        let packet = mqtt.publish("device/\(profile.serial)/request", withString: s, qos: .qos1)
        return packet >= 0 ? packet : nil
    }
}

enum Keychain {
    enum Pin { case accepted, changed, unavailable }

    static func pin(_ host: String, _ trust: SecTrust) -> Pin {
        guard let certificate = SecTrustGetCertificateAtIndex(trust, 0) else { return .unavailable }
        let data = SecCertificateCopyData(certificate) as Data
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let key = "printerPin.\(host)"
        if let old = get(key) { return old == hash ? .accepted : .changed }
        return set(key, hash) ? .accepted : .unavailable
    }

    @discardableResult
    static func set(_ key: String, _ value: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        guard !value.isEmpty else {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        if status != errSecItemNotFound { return false }
        return SecItemAdd(q.merging([kSecValueData as String: data]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
