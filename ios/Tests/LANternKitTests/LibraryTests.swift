import XCTest
@testable import LANternKit

final class LibraryTests: XCTestCase {
    func model(_ id: String) -> ModelSummary {
        ModelSummary(provider: "printables", id: id, title: "t", author: nil, thumbnail: nil, url: nil, likes: 0, nsfw: false)
    }

    func use(_ g: Double) -> FilamentUse {
        try! JSONDecoder().decode(FilamentUse.self, from: Data(#"{"id":1,"type":"PLA","color":"FF0000","used_g":\#(g)}"#.utf8))
    }

    func testFavoritesToggleAndHistoryDedupe() {
        var lib = Library()
        lib.toggleFavorite(model("1")); lib.toggleFavorite(model("2"))
        XCTAssertEqual(lib.favorites.map(\.id), ["2", "1"])
        lib.toggleFavorite(model("2"))
        XCTAssertFalse(lib.isFavorite(model("2")))

        lib.record(PrintRecord(title: "a", source: "x", sdPath: "cache/a.gcode.3mf", md5: "M"))
        lib.record(PrintRecord(title: "b", source: "x", sdPath: "cache/b.gcode.3mf", md5: "N"))
        lib.record(PrintRecord(title: "a again", source: "x", sdPath: "cache/a.gcode.3mf", md5: "M"))
        XCTAssertEqual(lib.history.map(\.title), ["a again", "b"])
    }

    func testHistoryIsCapped() {
        var lib = Library()
        for i in 0..<(Library.historyLimit + 5) { lib.record(PrintRecord(title: "\(i)", source: "x", sdPath: "p\(i)", md5: "")) }
        XCTAssertEqual(lib.history.count, Library.historyLimit)
        XCTAssertEqual(lib.history.first?.title, "\(Library.historyLimit + 4)")
    }

    func testInventoryDeductsAndFlagsLowOrShort() {
        var inv = Inventory()
        let spool = Spool(name: "Red PLA", material: "PLA", colorHex: "FF0000", totalGrams: 1000, remainingGrams: 150, slot: 2)
        inv.spools = [spool]
        XCTAssertEqual(inv.shortfalls(usage: [use(200)], mapping: [2]).count, 1)
        XCTAssertTrue(inv.shortfalls(usage: [use(50)], mapping: [2]).isEmpty)
        inv.deduct(usage: [use(60), use(10)], mapping: [2, 7])   // slot 7 has no spool: ignored
        XCTAssertEqual(inv.spools[0].remainingGrams, 90)
        XCTAssertEqual(inv.lowSpools.count, 1)
        inv.assign(spool.id, toSlot: nil)
        XCTAssertNil(inv.spool(inSlot: 2))
    }

    func testJSONFileRoundTrip() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var lib = Library(); lib.toggleFavorite(model("9"))
        JSONFile<Library>(url).save(lib)
        XCTAssertEqual(JSONFile<Library>(url).load(default: Library()), lib)
        XCTAssertEqual(JSONFile<Library>(url.appendingPathExtension("none")).load(default: Library()), Library())
    }

    func testCommandsJogReprintCalibrationAndLowTrays() {
        let jog = PrinterCommand.jog(.z, mm: -10)["print"] as! [String: Any]
        XCTAssertEqual(jog["param"] as? String, "G91\nG1 Z-10.0 F3000\nG90\n")
        let re = PrinterCommand.startPrint(sdPath: "/timelapse/../x.gcode.3mf", md5: "M", subtask: "s", amsMapping: [-1])["print"] as! [String: Any]
        XCTAssertEqual(re["url"] as? String, "file:///sdcard/timelapse/../x.gcode.3mf")
        XCTAssertEqual(re["use_ams"] as? Bool, false)
        let cal = PrinterCommand.calibrate([.bedLeveling, .vibration])["print"] as! [String: Any]
        XCTAssertEqual(cal["option"] as? Int, 6)

        var s = PrinterStatus()
        s.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [
            ["id": "0", "tray_type": "PLA", "remain": 5], ["id": "1", "tray_type": "PLA", "remain": 80]]]]]]])
        XCTAssertEqual(s.lowTrays().map(\.id), [0])
    }

    func testImportAndOptionsBuildExpectedRequest() {
        let c = ProxyClient(baseURL: URL(string: "http://h:8787")!, token: "t")
        let u = c.thumbnailURL(printerIP: "1.2.3.4", accessCode: "c", path: "/cache/a.gcode.3mf")!.absoluteString
        XCTAssertTrue(u.contains("api/printer/thumbnail") && u.contains("path=/cache/a.gcode.3mf") && u.contains("token=t"))
    }
}
