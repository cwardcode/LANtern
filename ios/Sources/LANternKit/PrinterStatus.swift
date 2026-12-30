import Foundation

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
    /// LANtern currently implements flat mapping and load commands for standard AMS units only.
    public var supportsLegacyMapping: Bool { (0...3).contains(amsId) && (0...3).contains(trayId) }
}

public struct AMSUnit: Equatable, Identifiable, Sendable {
    public var id: Int
    public var humidity: Int
    public var trays: [AMSTray]
}

public struct HMSEntry: Equatable, Sendable {
    public var attr: Int
    public var code: Int
}

public struct PrinterStatus: Equatable, Sendable {
    public var gcodeState = "IDLE"
    public var percent = 0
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
    public var activeTray = 255        // 254 external, 255 none
    public var hms: [HMSEntry] = []

    public init() {}

    /// Loaded trays at or below `threshold` percent remaining (unknown levels are ignored).
    public func lowTrays(threshold: Int = 15) -> [AMSTray] {
        ams.flatMap(\.trays).filter { !$0.type.isEmpty && $0.remain >= 0 && $0.remain <= threshold }
    }

    public var isPrinting: Bool { ["RUNNING", "PREPARE"].contains(gcodeState) }
    public var isPaused: Bool { gcodeState == "PAUSE" }

    /// Bambu reports are incremental: only changed keys are present, so merge field by field.
    public mutating func apply(report: [String: Any]) {
        guard let p = report["print"] as? [String: Any] else { return }
        if let v = p["gcode_state"] as? String { gcodeState = v }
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
        if let v = p["wifi_signal"] as? String { wifiSignal = v }
        if let lights = p["lights_report"] as? [[String: Any]],
           let l = lights.first(where: { $0["node"] as? String == "chamber_light" }) {
            chamberLight = (l["mode"] as? String) == "on"
        }
        if let list = p["hms"] as? [[String: Any]] {
            hms = list.compactMap {
                guard let a = Self.int($0["attr"]), let c = Self.int($0["code"]) else { return nil }
                return HMSEntry(attr: a, code: c)
            }
        }
        if let amsRoot = p["ams"] as? [String: Any] {
            if let v = Self.int(amsRoot["tray_now"]) { activeTray = v }
            if let units = amsRoot["ams"] as? [[String: Any]] { ams = units.compactMap(Self.parseUnit) }
        }
        if let vt = p["vt_tray"] as? [String: Any] {
            // The X1C reports the external spool as ID 255; keep one internal ID for it.
            var tray = vt
            tray["id"] = PrinterCommand.externalSpool
            externalSpool = Self.parseTray(tray, amsId: PrinterCommand.externalSpool, fallbackId: nil)
        }
    }

    // The printer reports fan speed on a 0-15 scale.
    static func fanPercent(_ raw: Int) -> Int { Int((Double(raw) / 15.0 * 100).rounded()) }

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let s = v as? String { return Int(s) }
        if let d = v as? Double { return Int(d) }
        return nil
    }

    static func double(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func parseUnit(_ u: [String: Any]) -> AMSUnit? {
        guard let id = int(u["id"]) else { return nil }
        let trays = (u["tray"] as? [[String: Any]] ?? []).compactMap { parseTray($0, amsId: id, fallbackId: nil) }
        return AMSUnit(id: id, humidity: int(u["humidity"]) ?? 0, trays: trays)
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
            tempMax: int(t["nozzle_temp_max"]) ?? 0
        )
    }
}
