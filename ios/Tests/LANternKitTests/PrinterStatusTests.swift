import XCTest
@testable import LANternKit

final class PrinterStatusTests: XCTestCase {
    func testIdleDoesNotShowPreviousJobProgress() {
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "FINISH", "mc_percent": 100, "subtask_name": "Cube", "layer_num": 20, "total_layer_num": 20]])
        XCTAssertEqual(status.displayedPercent, 100)
        status.apply(report: ["print": ["gcode_state": "IDLE"]])
        XCTAssertNil(status.displayedPercent)
        XCTAssertEqual(status.percent, 0)
        XCTAssertEqual(status.layer, 0)
        XCTAssertEqual(status.totalLayers, 0)
        XCTAssertEqual(status.jobName, "")
        status.apply(report: ["print": ["gcode_state": "RUNNING", "mc_percent": 35, "subtask_name": "New"]])
        XCTAssertEqual(status.displayedPercent, 35)
        status.apply(report: ["print": ["gcode_state": "PAUSE"]])
        XCTAssertEqual(status.displayedPercent, 35)
    }

    func testFinishedWithoutJobNameDoesNotDisplay100() {
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "FINISH", "mc_percent": 100, "subtask_name": ""]])
        XCTAssertNil(status.displayedPercent)
        status.apply(report: ["print": ["subtask_name": "Cube"]])
        XCTAssertEqual(status.displayedPercent, 100)
        status.apply(report: ["print": ["subtask_name": ""]])
        XCTAssertNil(status.displayedPercent)
    }

    func testNoJobHidesETAAndLayersEvenWhenPrinterRetainsThem() {
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "FINISH", "mc_percent": 100, "mc_remaining_time": 20, "layer_num": 10, "total_layer_num": 10, "subtask_name": ""]])
        XCTAssertNil(status.displayedRemainingMinutes)
        XCTAssertNil(status.displayedLayers)
        status.apply(report: ["print": ["subtask_name": "Cube"]])
        XCTAssertEqual(status.displayedRemainingMinutes, 20)
        XCTAssertEqual(status.displayedLayers, "Layer 10 of 10")
    }
    func testPrinterTopicValidationAndTelemetryAges() {
        XCTAssertEqual(PrinterTopic.serial("device/ABC-123/report"), "ABC-123")
        XCTAssertNil(PrinterTopic.serial("device/+/report"))
        XCTAssertNil(PrinterTopic.serial("device/ABC/request"))
        var status = PrinterStatus()
        status.apply(report: ["print": ["ams": ["ams": []]]])
        XCTAssertNotNil(status.amsReceived); XCTAssertNil(status.temperaturesReceived)
        status.apply(report: ["print": ["bed_temper": 24]])
        XCTAssertNotNil(status.temperaturesReceived)
    }
    func testPartialAMSTrayDoesNotEraseKnownFilament() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "state": 11, "tray_type": "PLA", "remain": 75]]]]]]])
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "state": 11]]]]]]])
        XCTAssertEqual(s.ams[0].trays[0].type, "PLA")
        XCTAssertEqual(s.ams[0].trays[0].remain, 75)
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "state": 0]]]]]]])
        XCTAssertEqual(s.ams[0].trays[0].type, "")
    }

    func testPartialTrayWithMaterialPreservesMissingFields() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "state": 11, "tray_type": "PLA", "tray_color": "FF0000FF", "remain": 75, "tag_uid": "ABC", "tray_weight": 250]]]]]]])
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "tray_type": "PLA"]]]]]]])
        let tray = s.ams[0].trays[0]
        XCTAssertEqual(tray.remain, 75); XCTAssertEqual(tray.tagUID, "ABC"); XCTAssertEqual(tray.spoolWeight, 250)
        XCTAssertEqual(tray.colorHex, "FF0000")
    }
    func testIncrementalMergeAndAMS() throws {
        var s = PrinterStatus()
        let full = """
        {"print":{"gcode_state":"RUNNING","mc_percent":42,"nozzle_temper":219.5,"cooling_fan_speed":"15",
        "ams":{"tray_now":"1","ams":[{"id":"0","humidity":"4","tray":[
        {"id":"0","tray_type":"PLA","tray_color":"FF0000FF","remain":80},
        {"id":"1","tray_type":"PETG","tray_color":"00FF00FF","remain":50}]}]}}}
        """
        s.apply(report: try JSONSerialization.jsonObject(with: Data(full.utf8)) as! [String: Any])
        s.apply(report: ["print": ["mc_percent": 43]])
        XCTAssertEqual(s.percent, 43)
        XCTAssertEqual(s.gcodeState, "RUNNING")
        XCTAssertEqual(s.partFan, 100)
        XCTAssertEqual(s.activeTray, 1)
        XCTAssertEqual(s.ams[0].trays[1].id, 1)
        XCTAssertEqual(s.ams[0].trays[1].colorHex, "00FF00")
    }

    func testStartPrintUsesAMS() {
        let m = PrinterCommand.startPrint(remoteName: "a.gcode.3mf", md5: "X", subtask: "t", amsMapping: [5, 0])
        let p = m["print"] as! [String: Any]
        XCTAssertEqual(p["use_ams"] as? Bool, true)
        XCTAssertEqual(p["ams_mapping"] as? [Int], [5, 0])
    }

    func testFanScaling() {
        let p = PrinterCommand.fan(1, percent: 100)["print"] as! [String: Any]
        XCTAssertEqual(p["param"] as? String, "M106 P1 S255\n")
    }

    func testMapperMatchesMaterialThenColor() throws {
        func tray(_ id: Int, _ type: String, _ color: String) -> AMSTray {
            AMSTray(id: id, amsId: 0, trayId: id, type: type, colorHex: color, remain: 100, infoIdx: "", tempMin: 0, tempMax: 0)
        }
        let json = #"{"id":"j","state":"done","error":null,"title":"t","filaments":[],"filament_info":[{"id":1,"type":"PLA","color":"FF0000","used_g":2},{"id":2,"type":"PETG","color":"0000FF","used_g":1},{"id":3,"type":"ABS","color":"000000","used_g":1}]}"#
        let job = try JSONDecoder().decode(SliceJob.self, from: Data(json.utf8))
        let map = FilamentMapper.suggest(needed: job.filamentInfo,
                                         trays: [tray(0, "PLA", "00FF00"), tray(1, "PLA", "EE0000"), tray(2, "PETG", "0000FF")])
        XCTAssertEqual(map, [1, 2, 254])
    }

    func testCameraURLCarriesTokenAndPrinter() {
        let c = ProxyClient(baseURL: URL(string: "http://h:8787")!, token: "tok")
        let u = c.cameraURL(printerIP: "10.0.0.5", accessCode: "123")!.absoluteString
        XCTAssertTrue(u.contains("/api/camera/mjpeg") && u.contains("ip=10.0.0.5") && u.contains("token=tok"))
    }

    func testModelSummaryDecodesNSFWFlag() throws {
        let json = #"{"provider":"printables","id":"1","title":"t","author":null,"thumbnail":null,"url":null,"likes":3,"nsfw":true}"#
        XCTAssertTrue(try JSONDecoder().decode(ModelSummary.self, from: Data(json.utf8)).nsfw)
    }

    func testStandardAMSMappingExcludesOtherUnitTypes() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["ams": ["ams": [
            ["id": "0", "tray": [["id": "0", "tray_type": "PLA"]]],
            ["id": "128", "tray": [["id": "0", "tray_type": "PLA"]]]
        ]]]])
        XCTAssertTrue(s.ams[0].trays[0].supportsLegacyMapping)
        XCTAssertFalse(s.ams[1].trays[0].supportsLegacyMapping)
    }

    func testMarketplaceIdentityIncludesProvider() throws {
        let decoder = JSONDecoder()
        let a = #"{"provider":"one","id":"1","title":"t","author":null,"thumbnail":null,"url":null,"likes":0,"nsfw":false}"#
        let b = #"{"provider":"two","id":"1","title":"t","author":null,"thumbnail":null,"url":null,"likes":0,"nsfw":false}"#
        let first = try decoder.decode(ModelSummary.self, from: Data(a.utf8))
        let second = try decoder.decode(ModelSummary.self, from: Data(b.utf8))
        XCTAssertNotEqual(first.marketplaceIdentity, second.marketplaceIdentity)
    }

    func testChamberFromDeviceReportAndExternalSpool255() {
        var status = PrinterStatus()
        status.apply(report: ["print": [
            "device": ["ctc": ["info": ["temp": (60 << 16) | 28]]],
            "vt_tray": ["id": "255", "tray_type": "PETG"],
        ]])
        XCTAssertEqual(status.chamber, 28)
        XCTAssertEqual(status.externalSpool?.id, PrinterCommand.externalSpool)
        XCTAssertEqual(status.externalSpool?.trayId, PrinterCommand.externalSpool)

        let cmd = PrinterCommand.setTray(amsId: 254, trayId: 254, colorHex: "ff0000", type: "PETG",
                                         infoIdx: "GFG99", tempMin: 220, tempMax: 260)
        let body = cmd["print"] as? [String: Any]
        XCTAssertEqual(body?["ams_id"] as? Int, 255)
        XCTAssertEqual(body?["tray_id"] as? Int, 254)
    }

    /// Field shapes taken from an X1C on firmware 01.12.01.00.
    func testOptionsStageAndAMSEnvironment() {
        var status = PrinterStatus()
        XCTAssertNil(status.autoRecovery)
        status.apply(report: ["print": [
            "gcode_state": "RUNNING", "stg_cur": 2, "home_flag": -1067072112, "nozzle_diameter": "0.4",
            "sdcard": true, "ipcam": ["ipcam_record": "enable"],
            "xcam": ["spaghetti_detector": true, "first_layer_inspector": false, "halt_print_sensitivity": "medium"],
            "ams": ["power_on_flag": true, "insert_flag": false,
                    "ams": [["id": "0", "humidity": "2", "humidity_raw": "34", "temp": "29.2", "tray": []]]],
        ]])
        XCTAssertEqual(status.stageName, "Preheating bed")
        XCTAssertEqual(status.autoRecovery, true)
        XCTAssertEqual(status.amsRemainEstimate, true)
        XCTAssertEqual(status.amsAutoRefill, true)
        XCTAssertEqual(status.promptSound, false)
        XCTAssertEqual(status.cameraRecording, true)
        XCTAssertEqual(status.spaghettiDetection, true)
        XCTAssertEqual(status.firstLayerInspection, false)
        XCTAssertEqual(status.amsReadOnInsert, false)
        XCTAssertEqual(status.ams[0].humidityPercent, 34)
        XCTAssertEqual(status.ams[0].temperature, 29.2)

        let cmd = PrinterCommand.detector(.spaghetti, on: false, sensitivity: "low")["xcam"] as? [String: Any]
        XCTAssertEqual(cmd?["module_name"] as? String, "spaghetti_detector")
        XCTAssertEqual(cmd?["control"] as? Bool, false)
        let option = PrinterCommand.option(.promptSound, on: true)["print"] as? [String: Any]
        XCTAssertEqual(option?["sound_enable"] as? Bool, true)
    }
}

final class SkipObjectTests: XCTestCase {
    func testSkippedObjectsAndCommand() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["s_obj": [114, 300]]])
        s.apply(report: ["print": ["mc_percent": 5]])
        XCTAssertEqual(s.skippedObjects, [114, 300])
        let print = PrinterCommand.skipObjects([114])["print"] as? [String: Any]
        XCTAssertEqual(print?["command"] as? String, "skip_objects")
        XCTAssertEqual(print?["obj_list"] as? [Int], [114])
    }

    func testDecodesProxyReplies() throws {
        let inspection = try JSONDecoder().decode(ModelInspection.self, from: Data("""
            {"plates": [{"index": 1, "name": "", "objects": ["a"], "thumbnail": "cG5n"}],
             "printer_model": "Bambu Lab A1 mini"}
            """.utf8))
        XCTAssertEqual(inspection.plates.first?.thumbnail, Data("png".utf8))
        XCTAssertTrue(inspection.needsArrange)
        let record = try JSONDecoder().decode(PrintRecord.self, from: Data("""
            {"id": "\(UUID().uuidString)", "date": 0, "title": "t", "source": "s", "sdPath": "p", "md5": "m", "filaments": []}
            """.utf8))
        XCTAssertNil(record.plate)
    }
}
