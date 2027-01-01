import Foundation

public enum PrinterTopic {
    public static func serial(_ topic: String) -> String? {
        let parts = topic.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "device", parts[2] == "report" else { return nil }
        let serial = String(parts[1])
        guard serial.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { return nil }
        return serial
    }
}

public struct AMSTray: Equatable, Identifiable, Sendable {
    public var id: Int            // global slot index: amsId * 4 + trayId
    public var amsId: Int
    public var trayId: Int
    public var type: String
    public var colorHex: String   // RRGGBB
    public var remain: Int        // percent, -1 unknown
    public var infoIdx: String
    public var tempMin: Int
    public var tempMax: Int
    public var kValue: Double? = nil
    public var tagUID: String = ""
    public var trayUUID: String = ""
    public var name: String = ""
    public var spoolWeight: Double?
    public var state: Int?
    public var reported: Bool = false
    public var fields: Set<String> = []
    /// LANtern currently implements flat mapping and load commands for standard AMS units only.
    public var supportsLegacyMapping: Bool { (0...3).contains(amsId) && (0...3).contains(trayId) }
}

public struct AMSUnit: Equatable, Identifiable, Sendable {
    public var id: Int
    public var humidity: Int
    public var humidityPercent: Int?
    public var temperature: Double?
    public var trays: [AMSTray]
}

public struct HMSEntry: Equatable, Sendable {
    public var attr: Int
    public var code: Int
}

public struct PrinterStatus: Equatable, Sendable {
    public var gcodeState = "IDLE"
    public var percent = 0
    public var percentReported = false
    public var stateReported = true
    public var remainingMinutes = 0
    public var layer = 0
    public var totalLayers = 0
    public var nozzle = 0.0, nozzleTarget = 0.0
    public var bed = 0.0, bedTarget = 0.0
    public var chamber = 0.0
    public var speedLevel = 2          // 1 silent, 2 standard, 3 sport, 4 ludicrous
    public var partFan = 0, auxFan = 0, chamberFan = 0   // percent
    public var jobName = ""
    public var chamberLight = false
    public var wifiSignal = ""
    public var ams: [AMSUnit] = []
    public var externalSpool: AMSTray?
    public var skippedObjects: [Int] = []
    public var command: String?
    public var sequenceID: String?
    public var commandResult: String?
    public var commandReason: String?
    public var printError: Int?
    public var activeTray = 255        // 254 external, 255 none
    public var hms: [HMSEntry] = []
    public var stage = -1
    public var nozzleDiameter = ""
    public var nozzleType = ""
    public var sdCard: Bool?
    public var cameraRecording: Bool?
    // AI monitoring and printer options. Nil until the printer reports them.
    public var firstLayerInspection: Bool?
    public var spaghettiDetection: Bool?
    public var printingMonitor: Bool?
    public var buildPlateDetection: Bool?
    public var haltSensitivity: String?
    public var homeFlag: Int?
    public var amsReadOnStartup: Bool?
    public var amsReadOnInsert: Bool?
    public var firmware = ""
    public var amsVersion = ""
    public var amsTypes: [Int] = []
    public var amsHardware: [Int: String] = [:]
    public var firmwareVersion = ""
    public var drying: [Int: Int] = [:]
    public var remoteDrying = false
    public var dryingReasons: [Int: [Int]] = [:]
    public var upgradeStatus = ""
    public var upgradeProgress = 0
    public var bedType = ""
    public var telemetry = false
    public var amsReceived: Date?
    public var temperaturesReceived: Date?

    public static let telemetryKeys = ["gcode_state", "mc_percent", "mc_remaining_time", "subtask_name", "layer_num", "total_layer_num", "stg_cur"]

    public var autoRecovery: Bool? { flag(0x10) }
    public var amsRemainEstimate: Bool? { flag(0x80) }
    public var amsAutoRefill: Bool? { flag(0x400) }
    public var promptSound: Bool? { flag(0x20000) }
    private func flag(_ bit: Int) -> Bool? { homeFlag.map { $0 & bit != 0 } }

    /// What the printer is doing right now, for the stages a user is likely to see.
    public var stageName: String? {
        let names = [
            1: "Auto bed leveling", 2: "Preheating bed", 3: "Vibration compensation", 4: "Changing filament",
            5: "Paused by G-code", 6: "Paused: filament ran out", 7: "Heating nozzle", 8: "Calibrating extrusion",
            9: "Scanning bed", 10: "Inspecting first layer", 11: "Identifying build plate",
            12: "Calibrating Micro Lidar", 13: "Homing toolhead", 14: "Cleaning nozzle", 15: "Checking nozzle temperature",
            16: "Paused by user", 17: "Paused: front cover fell", 18: "Calibrating Micro Lidar",
            19: "Calibrating flow", 20: "Paused: nozzle temperature fault", 21: "Paused: bed temperature fault",
            22: "Unloading filament", 23: "Paused: skipped step", 24: "Loading filament",
            25: "Calibrating motor noise", 26: "Paused: AMS lost", 27: "Paused: heatbreak fan slow",
            28: "Paused: chamber temperature fault", 29: "Cooling chamber", 30: "Paused by G-code",
            34: "Paused: first layer error", 35: "Paused: nozzle clog", 49: "Heating chamber",
            54: "Waiting for bed temperature",
        ]
        return isPrinting || isPaused ? names[stage] : nil
    }

    public init() {}

    /// Loaded trays at or below `threshold` percent remaining (unknown levels are ignored).
    public func lowTrays(threshold: Int = 15) -> [AMSTray] {
        ams.flatMap(\.trays).filter { !$0.type.isEmpty && $0.remain >= 0 && $0.remain <= threshold }
    }

    public var isPrinting: Bool { ["RUNNING", "PREPARE"].contains(gcodeState) }
    public var isPaused: Bool { gcodeState == "PAUSE" }
    public var hasActiveJob: Bool { isPrinting || isPaused }
    public var displayedPercent: Int? {
        if hasActiveJob { return min(100, max(0, percent)) }
        if gcodeState == "FINISH" && !jobName.isEmpty { return 100 }
        if gcodeState == "FAILED" && !jobName.isEmpty { return min(100, max(0, percent)) }
        return nil
    }
    public var jobDetailsAvailable: Bool { hasActiveJob || (gcodeState == "FINISH" || gcodeState == "FAILED") && !jobName.isEmpty }
    public var displayedRemainingMinutes: Int? { jobDetailsAvailable && remainingMinutes > 0 ? remainingMinutes : nil }
    public var displayedLayers: String? { jobDetailsAvailable && totalLayers > 0 ? "Layer \(layer) of \(totalLayers)" : nil }
    public var recoveryHint: String? {
        switch stage {
        case 6: return "Filament ran out. Check the spool and AMS path before resuming."
        case 17: return "The front cover opened. Close it and check the printer before resuming."
        case 20, 21, 28: return "A temperature fault paused the print. Check the exact alert and printer screen before resuming."
        case 23: return "A step was lost. Check for an obstruction and whether the print is still attached before resuming."
        case 26: return "The AMS connection was lost. Check the filament path and AMS connection."
        case 27: return "The heatbreak fan is slow. Inspect the fan and follow the printer's alert before resuming."
        case 34: return "The first-layer inspection failed. Check adhesion and the exact alert before deciding whether to retry."
        case 35: return "The nozzle may be clogged. Follow the printer's alert; let it cool before inspecting it."
        default: return gcodeState == "FAILED" ? "Check the printer screen and any HMS alert before retrying." : nil
        }
    }

    /// Bambu reports are incremental: only changed keys are present, so merge field by field.
    public mutating func apply(report: [String: Any]) {
        guard let p = report["print"] as? [String: Any] else {
            stateReported = false; percentReported = false; telemetry = false
            return
        }
        percentReported = Self.int(p["mc_percent"]) != nil
        stateReported = p["gcode_state"] is String
        telemetry = Self.telemetryKeys.contains(where: { p[$0] != nil })
        if p["ams"] != nil { amsReceived = Date() }
        if ["nozzle_temper", "bed_temper", "chamber_temper"].contains(where: { p[$0] != nil }) { temperaturesReceived = Date() }
        command = p["command"] as? String
        if let v = p["sequence_id"] { sequenceID = "\(v)" } else { sequenceID = nil }
        if let v = p["result"] { commandResult = "\(v)" } else { commandResult = nil }
        commandReason = p["reason"] as? String ?? p["msg"] as? String
        if let v = Self.int(p["print_error"]) { printError = v }
        if let upgrade = p["upgrade_state"] as? [String: Any] {
            if let value = upgrade["status"] as? String { upgradeStatus = value }
            if let value = Self.int(upgrade["progress"]) { upgradeProgress = value }
        }
        if let v = p["gcode_state"] as? String {
            if v == "IDLE" && gcodeState != "IDLE" {
                percent = 0; remainingMinutes = 0; layer = 0; totalLayers = 0; jobName = ""
            }
            if (v == "PREPARE" || v == "RUNNING") && gcodeState != v && gcodeState != "PAUSE" {
                if let name = p["subtask_name"] as? String, !name.isEmpty, name != jobName { percent = 0; layer = 0; totalLayers = 0 }
            }
            gcodeState = v
        }
        if let flags = p["fun2"] as? String, let value = Int(flags, radix: 16) { remoteDrying = value & (1 << 5) != 0 }
        if let v = p["version"] as? String { firmware = v }
        if let v = p["firmware"] as? String { firmware = v }
        if let v = p["module"] as? [String: Any], let ota = v["ota"] as? [String: Any],
           let version = ota["version"] as? String { firmwareVersion = version }
        if let v = Self.int(p["mc_percent"]) { percent = v }
        if let v = Self.int(p["mc_remaining_time"]) { remainingMinutes = v }
        if let v = Self.int(p["layer_num"]) { layer = v }
        if let v = Self.int(p["total_layer_num"]) { totalLayers = v }
        if let v = Self.double(p["nozzle_temper"]) { nozzle = v }
        if let v = Self.double(p["nozzle_target_temper"]) { nozzleTarget = v }
        if let v = Self.double(p["bed_temper"]) { bed = v }
        if let v = Self.double(p["bed_target_temper"]) { bedTarget = v }
        if let v = Self.double(p["chamber_temper"]) { chamber = v }
        // Newer firmware (seen on X1C 01.12) reports the chamber only here; the high 16 bits hold the target.
        if let device = p["device"] as? [String: Any], let ctc = device["ctc"] as? [String: Any],
           let info = ctc["info"] as? [String: Any], let v = Self.int(info["temp"]) {
            chamber = Double(v & 0xFFFF)
        }
        if let v = Self.int(p["spd_lvl"]) { speedLevel = v }
        if let v = Self.int(p["cooling_fan_speed"]) { partFan = Self.fanPercent(v) }
        if let v = Self.int(p["big_fan1_speed"]) { auxFan = Self.fanPercent(v) }
        if let v = Self.int(p["big_fan2_speed"]) { chamberFan = Self.fanPercent(v) }
        if let v = p["subtask_name"] as? String { jobName = v }
        if let v = p["s_obj"] as? [Any] { skippedObjects = v.compactMap(Self.int) }
        if let v = p["wifi_signal"] as? String { wifiSignal = v }
        if let v = Self.int(p["stg_cur"]) { stage = v }
        if let v = p["nozzle_diameter"] { nozzleDiameter = "\(v)" }
        if let v = p["nozzle_type"] as? String { nozzleType = v }
        if let v = p["bed_type"] as? String { bedType = v }
        if let v = p["buildplate_type"] as? String { bedType = v }
        if let v = p["sdcard"] as? Bool { sdCard = v }
        if let v = Self.int(p["home_flag"]) { homeFlag = v }
        if let v = (p["ipcam"] as? [String: Any])?["ipcam_record"] as? String { cameraRecording = v == "enable" }
        if let xcam = p["xcam"] as? [String: Any] {
            if let v = xcam["first_layer_inspector"] as? Bool { firstLayerInspection = v }
            if let v = xcam["spaghetti_detector"] as? Bool { spaghettiDetection = v }
            if let v = xcam["printing_monitor"] as? Bool { printingMonitor = v }
            if let v = xcam["buildplate_marker_detector"] as? Bool { buildPlateDetection = v }
            if let v = xcam["halt_print_sensitivity"] as? String { haltSensitivity = v }
        }
        if let lights = p["lights_report"] as? [[String: Any]],
           let l = lights.first(where: { $0["node"] as? String == "chamber_light" }) {
            chamberLight = (l["mode"] as? String) == "on"
        }
        if let raw = p["hms"] as? [Any], raw.isEmpty { hms = [] }
        else if let list = p["hms"] as? [[String: Any]] {
            hms = list.compactMap {
                guard let a = Self.int($0["attr"]), let c = Self.int($0["code"]) else { return nil }
                return HMSEntry(attr: a, code: c)
            }
        }
        if let amsRoot = p["ams"] as? [String: Any] {
            if let v = amsRoot["version"] as? String { amsVersion = v }
            if let units = amsRoot["ams"] as? [[String: Any]] {
                amsTypes = units.compactMap { Self.int($0["id"]) }
                for unit in units {
                    if let id = Self.int(unit["id"]), let remaining = Self.int(unit["drying_remain"]) ?? Self.int(unit["dry_time"]) { drying[id] = remaining }
                    if let id = Self.int(unit["id"]), let type = unit["type"] as? String { amsHardware[id] = type }
                    if let id = Self.int(unit["id"]), let info = unit["info"] as? String, let value = Int(info, radix: 16) {
                        let model = value & 0xF
                        if model == 3 { amsHardware[id] = "AMS 2 Pro" }
                        if model == 4 { amsHardware[id] = "AMS-HT" }
                    }
                    if let id = Self.int(unit["id"]), let reasons = unit["dry_sf_reason"] as? [Any] { dryingReasons[id] = reasons.compactMap(Self.int) }
                }
            }
            if let v = Self.int(amsRoot["tray_now"]) { activeTray = v }
            if let v = amsRoot["power_on_flag"] as? Bool { amsReadOnStartup = v }
            if let v = amsRoot["insert_flag"] as? Bool { amsReadOnInsert = v }
            if let units = amsRoot["ams"] as? [[String: Any]] {
                for unit in units {
                    guard let id = Self.int(unit["id"]), let raw = unit["tray"] as? [[String: Any]] else { continue }
                    let parsed = raw.compactMap { Self.parseTray($0, amsId: id, fallbackId: nil) }
                    if let i = ams.firstIndex(where: { $0.id == id }) {
                        var previous = ams[i]
                        for tray in parsed {
                            if let j = previous.trays.firstIndex(where: { $0.id == tray.id }) {
                                previous.trays[j] = Self.mergeTray(previous.trays[j], tray)
                            } else { previous.trays.append(tray) }
                        }
                        if let h = Self.int(unit["humidity"]) { previous.humidity = h }
                        if let h = Self.int(unit["humidity_raw"]) { previous.humidityPercent = h }
                        if let t = Self.double(unit["temp"]) { previous.temperature = t }
                        ams[i] = previous
                    } else if let parsed = Self.parseUnit(unit) { ams.append(parsed) }
                }
            }
        }
        if let vt = p["vt_tray"] as? [String: Any] {
            // The X1C reports the external spool as ID 255; keep one internal ID for it.
            var tray = vt
            tray["id"] = PrinterCommand.externalSpool
            if let parsed = Self.parseTray(tray, amsId: PrinterCommand.externalSpool, fallbackId: nil) {
                externalSpool = externalSpool.map { Self.mergeTray($0, parsed) } ?? parsed
            }
        }
    }

    // The printer reports fan speed on a 0-15 scale.
    static func fanPercent(_ raw: Int) -> Int { Int((Double(raw) / 15.0 * 100).rounded()) }

    public static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let s = v as? String { return Int(s) }
        if let d = v as? Double { return Int(d) }
        return nil
    }

    public static func double(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    public static func parseUnit(_ u: [String: Any]) -> AMSUnit? {
        guard let id = int(u["id"]) else { return nil }
        let trays = (u["tray"] as? [[String: Any]] ?? []).compactMap { parseTray($0, amsId: id, fallbackId: nil) }
        return AMSUnit(id: id, humidity: int(u["humidity"]) ?? 0, humidityPercent: int(u["humidity_raw"]),
                       temperature: double(u["temp"]), trays: trays)
    }

    public static func reportedTrays(_ report: [String: Any]) -> [AMSTray] {
        guard let p = report["print"] as? [String: Any], let ams = p["ams"] as? [String: Any] else { return [] }
        let raw = ams["ams"] as? [[String: Any]] ?? []
        return raw.compactMap(parseUnit).flatMap(\.trays).filter(\.reported)
    }

    static func parseTray(_ t: [String: Any], amsId: Int, fallbackId: Int?) -> AMSTray? {
        guard let trayId = int(t["id"]) ?? fallbackId else { return nil }
        let color = (t["tray_color"] as? String ?? "").prefix(6)
        return AMSTray(
            id: amsId == 254 ? 254 : amsId * 4 + trayId,
            amsId: amsId, trayId: trayId,
            type: t["tray_type"] as? String ?? "",
            colorHex: String(color),
            remain: int(t["remain"]) ?? -1,
            infoIdx: t["tray_info_idx"] as? String ?? "",
            tempMin: int(t["nozzle_temp_min"]) ?? 0,
            tempMax: int(t["nozzle_temp_max"]) ?? 0,
            kValue: double(t["k"]) ?? double(t["k_value"]),
            tagUID: Self.identifier(t["tag_uid"]), trayUUID: Self.identifier(t["tray_uuid"]),
            name: (t["tray_name"] as? String ?? t["filament_name"] as? String ?? t["tray_sub_brands"] as? String ?? ""),
            spoolWeight: double(t["tray_weight"]), state: int(t["state"]), reported: t["tray_type"] != nil || int(t["state"]) == 0,
            fields: Set(t.keys)
        )
    }

    static func mergeTray(_ old: AMSTray, _ new: AMSTray) -> AMSTray {
        if new.type.isEmpty && (new.state == 0 || new.state == nil && new.fields.contains("tray_type")) {
            var empty = old; empty.type = ""; empty.state = 0; empty.reported = true; empty.tagUID = ""; empty.trayUUID = ""; empty.remain = -1
            return empty
        }
        if !new.reported { return old }
        var merged = old
        if new.fields.contains("tray_type"), !new.type.isEmpty || new.state == 0 { merged.type = new.type }
        if new.fields.contains("tray_color") { merged.colorHex = new.colorHex }
        if new.fields.contains("remain") { merged.remain = new.remain }
        if new.fields.contains("tray_info_idx") { merged.infoIdx = new.infoIdx }
        if new.fields.contains("nozzle_temp_min") { merged.tempMin = new.tempMin }
        if new.fields.contains("nozzle_temp_max") { merged.tempMax = new.tempMax }
        if new.fields.contains("k") || new.fields.contains("k_value") { merged.kValue = new.kValue }
        if new.fields.contains("tag_uid") { merged.tagUID = new.tagUID }
        if new.fields.contains("tray_uuid") { merged.trayUUID = new.trayUUID }
        if ["tray_name","filament_name","tray_sub_brands"].contains(where: new.fields.contains) { merged.name = new.name }
        if new.fields.contains("tray_weight") { merged.spoolWeight = new.spoolWeight }
        if new.fields.contains("state") { merged.state = new.state }
        merged.reported = true
        merged.fields = old.fields.union(new.fields)
        return merged
    }

    static func identifier(_ value: Any?) -> String {
        let raw = (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.contains(where: { $0 != "0" && $0 != "-" }) else { return "" }
        return raw
    }
}
