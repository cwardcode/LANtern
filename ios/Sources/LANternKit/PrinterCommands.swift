import Foundation

public enum PrinterCommand {
    public static let externalSpool = 254
    public static let unload = 255

    public static func pushAll() -> [String: Any] {
        ["pushing": ["sequence_id": "0", "command": "pushall"]]
    }

    static func print(_ command: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var body: [String: Any] = ["sequence_id": "0", "command": command]
        body.merge(extra) { $1 }
        return ["print": body]
    }

    public static func pause() -> [String: Any] { print("pause", ["param": ""]) }
    public static func resume() -> [String: Any] { print("resume", ["param": ""]) }
    public static func stop() -> [String: Any] { print("stop", ["param": ""]) }

    /// 1 silent, 2 standard, 3 sport, 4 ludicrous
    public static func speed(level: Int) -> [String: Any] { print("print_speed", ["param": String(level)]) }

    public static func gcode(_ lines: String) -> [String: Any] {
        print("gcode_line", ["param": lines.hasSuffix("\n") ? lines : lines + "\n"])
    }

    public static func nozzleTemp(_ c: Int) -> [String: Any] { gcode("M104 S\(c)") }
    public static func bedTemp(_ c: Int) -> [String: Any] { gcode("M140 S\(c)") }

    /// fan: 1 part cooling, 2 auxiliary, 3 chamber. percent 0-100.
    public static func fan(_ fan: Int, percent: Int) -> [String: Any] {
        gcode("M106 P\(fan) S\(Int((Double(max(0, min(100, percent))) * 2.55).rounded()))")
    }

    public static func chamberLight(on: Bool) -> [String: Any] {
        ["system": [
            "sequence_id": "0", "command": "ledctrl", "led_node": "chamber_light",
            "led_mode": on ? "on" : "off", "led_on_time": 500, "led_off_time": 500,
            "loop_times": 0, "interval_time": 0,
        ]]
    }

    public static func home() -> [String: Any] { gcode("G28") }

    /// Load the filament in a global AMS slot (amsId*4+trayId), 254 for the external spool.
    public static func loadFilament(slot: Int, tempC: Int) -> [String: Any] {
        print("ams_change_filament", ["target": slot, "curr_temp": tempC, "tar_temp": tempC])
    }

    public static func unloadFilament() -> [String: Any] {
        print("ams_change_filament", ["target": unload, "curr_temp": 220, "tar_temp": 220])
    }

    public static func setTray(amsId: Int, trayId: Int, colorHex: String, type: String,
                               infoIdx: String, tempMin: Int, tempMax: Int) -> [String: Any] {
        print("ams_filament_setting", [
            "ams_id": amsId, "tray_id": trayId, "tray_color": colorHex.uppercased() + "FF",
            "nozzle_temp_min": tempMin, "nozzle_temp_max": tempMax, "tray_type": type,
            "setting_id": "", "tray_info_idx": infoIdx,
        ])
    }

    public struct PrintOptions: Sendable {
        public var bedLeveling = true, flowCalibration = true, vibrationCalibration = true
        public var layerInspect = true, timelapse = false
        public var bedType = "auto"
        public init() {}
    }

    /// `amsMapping[i]` is the global AMS slot for the i-th filament in the sliced file (-1 = external spool).
    public static func startPrint(remoteName: String, md5: String, subtask: String, plate: Int = 1,
                                  amsMapping: [Int], options: PrintOptions = .init()) -> [String: Any] {
        print("project_file", [
            "param": "Metadata/plate_\(plate).gcode",
            "project_id": "0", "profile_id": "0", "task_id": "0", "subtask_id": "0",
            "subtask_name": subtask, "file": "",
            "url": "file:///sdcard/cache/\(remoteName)",
            "md5": md5,
            "timelapse": options.timelapse, "bed_type": options.bedType,
            "bed_leveling": options.bedLeveling, "flow_cali": options.flowCalibration,
            "vibration_cali": options.vibrationCalibration, "layer_inspect": options.layerInspect,
            "use_ams": amsMapping.contains { $0 >= 0 && $0 != externalSpool },
            "ams_mapping": amsMapping,
        ])
    }

    public static func data(_ message: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
    }
}
