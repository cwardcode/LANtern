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

    public static func firmwareMQTT(sequence: String = "0") -> [String: Any] {
        ["user_id": "0", "upgrade": ["sequence_id": sequence, "command": "upgrade_history", "src_id": 2,
          "firmware_optional": ["firmware": ["version": Firmware.mqttLast, "url": Firmware.mqttURL,
                                             "force_update": false, "description": "", "status": "release"], "ams": []]]]
    }

    /// Stop printing individual objects; `ids` are the slicer's label IDs.
    public static func skipObjects(_ ids: [Int]) -> [String: Any] { print("skip_objects", ["obj_list": ids]) }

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
        // The printer addresses the external spool as unit 255, tray 254.
        let external = amsId == externalSpool
        return print("ams_filament_setting", [
            "ams_id": external ? 255 : amsId, "tray_id": external ? externalSpool : trayId, "tray_color": colorHex.uppercased() + "FF",
            "nozzle_temp_min": tempMin, "nozzle_temp_max": tempMax, "tray_type": type,
            "setting_id": "", "tray_info_idx": infoIdx,
        ])
    }

    public enum Detector: String, Sendable {
        case firstLayer = "first_layer_inspector", spaghetti = "spaghetti_detector"
        case printing = "printing_monitor", buildPlate = "buildplate_marker_detector"
    }

    public static func detector(_ detector: Detector, on: Bool, sensitivity: String? = nil) -> [String: Any] {
        var body: [String: Any] = [
            "sequence_id": "0", "command": "xcam_control_set", "module_name": detector.rawValue,
            "control": on, "enable": on, "print_halt": true,
        ]
        if let sensitivity { body["halt_print_sensitivity"] = sensitivity }
        return ["xcam": body]
    }

    public enum Option: String, Sendable {
        case autoRecovery = "auto_recovery", amsAutoRefill = "auto_switch_filament", promptSound = "sound_enable"
    }

    public static func option(_ option: Option, on: Bool) -> [String: Any] {
        print("print_option", [option.rawValue: on])
    }

    public static func cameraRecording(on: Bool) -> [String: Any] {
        ["camera": ["sequence_id": "0", "command": "ipcam_record_set", "control": on ? "enable" : "disable"]]
    }

    public struct PrintOptions: Codable, Equatable, Hashable, Sendable {
        public var bedLeveling = true, flowCalibration = true, vibrationCalibration = true
        public var layerInspect = true, timelapse = false
        public var bedType = "auto"
        public init() {}
    }

    /// `amsMapping[i]` is the global AMS slot for the i-th filament in the sliced file (-1 = external spool).
    public static func startPrint(remoteName: String, md5: String, subtask: String, plate: Int = 1,
                                  amsMapping: [Int], options: PrintOptions = .init()) -> [String: Any] {
        startPrint(sdPath: remoteName, md5: md5, subtask: subtask, plate: plate,
                   amsMapping: amsMapping, options: options)
    }

    /// Start (or reprint) a sliced file already on the printer; `sdPath` is relative to the SD card root.
    public static func startPrint(sdPath: String, md5: String, subtask: String, plate: Int = 1,
                                  amsMapping: [Int], options: PrintOptions = .init(), sequenceID: String = "0") -> [String: Any] {
        let clean = sdPath.hasPrefix("/") ? String(sdPath.dropFirst()) : sdPath
        return print("project_file", [
            "sequence_id": sequenceID,
            "param": "Metadata/plate_\(plate).gcode",
            "project_id": "0", "profile_id": "0", "task_id": "0", "subtask_id": "0",
            "subtask_name": subtask, "file": "",
            "url": "file:///sdcard/\(clean)",
            "md5": md5,
            "timelapse": options.timelapse, "bed_type": options.bedType,
            "bed_leveling": options.bedLeveling, "flow_cali": options.flowCalibration,
            "vibration_cali": options.vibrationCalibration, "layer_inspect": options.layerInspect,
            "use_ams": amsMapping.contains { $0 >= 0 && $0 != externalSpool },
            "ams_mapping": amsMapping,
        ])
    }

    public enum Axis: String, Sendable { case x = "X", y = "Y", z = "Z" }

    /// Relative jog. Z moves the bed on the X1C. Wrapped in G91/G90 so absolute mode is restored.
    public static func jog(_ axis: Axis, mm: Double, feed: Int = 3000) -> [String: Any] {
        gcode("G91\nG1 \(axis.rawValue)\(mm) F\(feed)\nG90")
    }

    /// Positive extrudes, negative retracts. The caller must make sure the nozzle is hot.
    public static func extrude(mm: Double, feed: Int = 300) -> [String: Any] {
        gcode("M83\nG1 E\(mm) F\(feed)")
    }

    /// Bit flags for the `calibration` command (from community docs; verify on your firmware).
    public struct Calibration: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let lidar = Calibration(rawValue: 1)
        public static let bedLeveling = Calibration(rawValue: 2)
        public static let vibration = Calibration(rawValue: 4)
        public static let motorNoise = Calibration(rawValue: 8)
    }

    public static func calibrate(_ options: Calibration) -> [String: Any] {
        print("calibration", ["option": options.rawValue])
    }

    public static func amsSettings(amsId: Int, readOnStartup: Bool, readOnInsert: Bool, remainingEstimate: Bool) -> [String: Any] {
        print("ams_user_setting", ["ams_id": amsId, "startup_read_option": readOnStartup,
                                   "tray_read_option": readOnInsert, "calibrate_remain_flag": remainingEstimate])
    }

    public static func amsDrying(amsId: Int, filament: String, temperature: Int, hours: Int) -> [String: Any] {
        print("ams_filament_drying", ["ams_id": amsId, "mode": 1, "filament": filament, "temp": temperature,
                                      "duration": hours, "humidity": 0, "rotate_tray": false,
                                      "cooling_temp": 50, "close_power_conflict": false])
    }

    public static func stopDrying(amsId: Int) -> [String: Any] {
        print("ams_filament_drying", ["ams_id": amsId, "mode": 0, "filament": "", "temp": 0,
                                      "duration": 0, "humidity": 0, "rotate_tray": false,
                                      "cooling_temp": 0, "close_power_conflict": false])
    }


    public static func data(_ message: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
    }
}
