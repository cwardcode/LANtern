import XCTest
@testable import LANternKit

final class PrinterStatusTests: XCTestCase {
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
}
