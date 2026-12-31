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

    private var mqtt: CocoaMQTT?
    private let liveActivity = LiveActivityManager()
    private var warnedLowSlots = Set<Int>()

    init() {
        library = libraryFile.load(default: Library())
        inventory = inventoryFile.load(default: Inventory())
        presets = presetsFile.load(default: [])
        if let data = UserDefaults.standard.data(forKey: "lastSlice") { lastSlice = try? JSONDecoder().decode(SliceJob.self, from: data) }
        liveActivity.register = { [weak self] kind, token in
            _ = try? await self?.proxy?.registerPush(kind: kind, token: token)
        }
        liveActivity.observe()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.expireSubmissions()
            }
        }
    }

    func rememberSlice(_ job: SliceJob) {
        lastSlice = job
        UserDefaults.standard.set(try? JSONEncoder().encode(job), forKey: "lastSlice")
    }

    func savePreset(_ preset: PrintPreset) {
        if let i = presets.firstIndex(where: { $0.id == preset.id }) { presets[i] = preset }
        else { presets.insert(preset, at: 0) }
    }

    /// The file being printed, if LANtern started it (the printer doesn't report a usable path).
    var currentPrint: ActivePrint? {
        guard let data = UserDefaults.standard.data(forKey: "activePrint"),
              let print = try? JSONDecoder().decode(ActivePrint.self, from: data),
              print.title == status.jobName else { return nil }
        return print
    }

    var proxy: ProxyClient? {
        URL(string: proxyURL).map { ProxyClient(baseURL: $0, token: proxyToken) }
    }

    func saveSettings() {
        UserDefaults.standard.set(printerIP, forKey: "ip")
        UserDefaults.standard.set(serial, forKey: "serial")
        UserDefaults.standard.set(proxyURL, forKey: "proxy")
        let codeSaved = Keychain.set("accessCode", accessCode)
        let tokenSaved = Keychain.set("proxyToken", proxyToken)
        saveError = codeSaved && tokenSaved ? nil
            : "Couldn't save the access code or token to the Keychain. They will be lost when the app restarts."
    }

    func connect() {
        mqtt?.disconnect()
        connected = false
        hasPrinterStatus = false
        lastError = nil
        liveActivity.resendTokens()
        guard !printerIP.isEmpty, !accessCode.isEmpty else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let c = CocoaMQTT(clientID: "lantern-\(UUID().uuidString.prefix(8))", host: printerIP, port: 8883)
        c.username = "bblp"
        c.password = accessCode
        c.enableSSL = true
        c.allowUntrustCACertificate = true  // printer presents a self-signed certificate
        c.keepAlive = 30
        c.autoReconnect = true
        c.didReceiveTrust = { _, _, completion in completion(true) }
        c.didConnectAck = { [weak self] client, ack in
            Task { @MainActor in
                guard let self else { return }
                self.connected = ack == .accept
                if ack == .accept {
                    self.lastError = nil
                    client.subscribe(self.serial.isEmpty ? "device/+/report" : "device/\(self.serial)/report")
                    self.send(PrinterCommand.pushAll())
                } else {
                    self.lastError = "Connection refused: check the access code"
                }
            }
        }
        c.didDisconnect = { [weak self] _, _ in
            Task { @MainActor in
                self?.connected = false
                self?.hasPrinterStatus = false
            }
        }
        c.didReceiveMessage = { [weak self] _, msg, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(msg.payload)) as? [String: Any] else { return }
            let topicSerial = msg.topic.split(separator: "/").dropFirst().first.map(String.init)
            Task { @MainActor in
                guard let self else { return }
                if self.serial.isEmpty, let topicSerial {
                    // Learned from the wildcard subscription; persist it and request a full status push.
                    self.serial = topicSerial
                    UserDefaults.standard.set(topicSerial, forKey: "serial")
                    self.send(PrinterCommand.pushAll())
                }
                let before = self.status.gcodeState
                self.status.apply(report: obj)
                self.syncHistory()
                if let p = obj["print"] as? [String: Any], p["gcode_state"] is String {
                    self.hasPrinterStatus = true
                }
                self.notifyIfNeeded(from: before, to: self.status.gcodeState)
                // Until the first full report the state is a placeholder that would end a push-started activity.
                if self.hasPrinterStatus { self.liveActivity.update(self.status) }
                self.warnLowFilament()
            }
        }
        mqtt = c
        _ = c.connect()
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Warn once per slot when AMS reports low filament, and when a tracked spool drops below its threshold.
    private func warnLowFilament() {
        let trays = status.lowTrays().filter(\.supportsLegacyMapping)
        let low = Set(trays.map(\.id))
        for t in trays where !warnedLowSlots.contains(t.id) {
            notify("Filament running low", "AMS \(t.amsId + 1) slot \(t.trayId + 1) (\(t.type)) is at \(t.remain)%.")
        }
        warnedLowSlots = low
    }

    /// Records a submitted attempt; only confirmed progress deducts usage.
    @discardableResult
    func launch(_ record: PrintRecord, mapping: [Int], options: PrinterCommand.PrintOptions) -> Bool {
        let plate = record.plate ?? 1
        var record = record
        if record.state != nil { record.retry() }
        record.state = .submitted
        record.sequenceID = String(Int.random(in: 100000...999999))
        record.mapping = mapping
        record.spoolIDs = mapping.map { inventory.spool(inSlot: $0)?.id }
        if var preset = record.preset { preset.options = options; record.preset = preset }
        guard send(PrinterCommand.startPrint(sdPath: record.sdPath, md5: record.md5, subtask: record.title,
                                             plate: plate, amsMapping: mapping.map { $0 == PrinterCommand.externalSpool ? -1 : $0 },
                                             options: options, sequenceID: record.sequenceID ?? "0")) else { return false }
        let active = ActivePrint(title: record.title, sdPath: record.sdPath, plate: plate)
        UserDefaults.standard.set(try? JSONEncoder().encode(active), forKey: "activePrint")
        library.record(record)
        for s in inventory.lowSpools where s.slot != nil {
            notify("Spool running low", "\(s.name) has about \(Int(s.remainingGrams)) g left.")
        }
        return true
    }

    private func syncHistory() {
        guard let i = library.history.firstIndex(where: { r in
            guard let state = r.state, !r.terminal else { return false }
            return r.title == status.jobName || (r.sequenceID == status.sequenceID && status.command == "project_file") ||
                (state == .running || state == .paused || state == .preparing) && status.jobName.isEmpty
        }) else { return }
        var record = library.history[i]
        let before = record.state
        record.apply(status)
        if record.started != nil { inventory.settle(&record) }
        if before != record.state || library.history[i] != record { library.update(record) }
    }

    private func expireSubmissions() {
        for var record in library.history where record.state == .submitted || record.state == .accepted {
            record.timeout()
            if record.state == .unconfirmed { library.update(record) }
        }
    }

    func setUsage(_ record: PrintRecord, grams: [Double]) {
        guard record.state == .failed || record.state == .stopped, grams.count == record.filaments.count else { return }
        var record = record
        record.usageOverride = grams.map { max(0, $0) }
        inventory.settle(&record)
        library.update(record)
    }

    private func notifyIfNeeded(from old: String, to new: String) {
        guard old != new else { return }
        let text: (String, String)?
        switch (old, new) {
        case ("RUNNING", "FINISH"): text = ("Print finished", status.jobName)
        case (_, "FAILED"): text = ("Print failed", status.jobName)
        case ("RUNNING", "PAUSE"): text = ("Print paused", "Your printer needs attention.")
        default: text = nil
        }
        guard let (title, body) = text else { return }
        notify(title, body)
    }

    @discardableResult
    func send(_ message: [String: Any]) -> Bool {
        let data = PrinterCommand.data(message)
        guard connected, let mqtt, !serial.isEmpty else {
            lastError = "Printer is disconnected or its serial number is unknown. Reconnect before sending commands."
            return false
        }
        guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else {
            lastError = "Unable to encode printer command."
            return false
        }
        mqtt.publish("device/\(serial)/request", withString: s, qos: .qos1)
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
