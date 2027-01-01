import XCTest
@testable import LANternKit

final class LibraryTests: XCTestCase {
    func testCorruptStorageIsPreservedAndExplicitRecoveryWorks() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID()).json")
        defer { for p in [url, url.appendingPathExtension("corrupt"), url.appendingPathExtension("previous")] { try? FileManager.default.removeItem(at: p) } }
        let file = JSONFile<Library>(url)
        try Data("invalid".utf8).write(to: url)
        XCTAssertThrowsError(try file.loadChecked(default: Library()))
        XCTAssertEqual(try Data(contentsOf: url.appendingPathExtension("corrupt")), Data("invalid".utf8))
        XCTAssertThrowsError(try file.saveChecked(Library()))
        try file.recover(Library())
        XCTAssertEqual(try file.loadChecked(default: Library()), Library())
    }

    func testPrintAttemptIdentityAndTimeout() {
        var a = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        a.printerID = UUID(); a.state = .submitted; a.sequenceID = "123"; a.lastSent = Date().addingTimeInterval(-10)
        var b = a; b.id = UUID()
        XCTAssertTrue(a.sameAttempt(as: b))
        a.timeout(); XCTAssertEqual(a.state, .submitted)
        a.lastSent = Date().addingTimeInterval(-40); a.timeout(); XCTAssertEqual(a.state, .unconfirmed)
        a.retry(); XCTAssertNil(a.sequenceID); XCTAssertNil(a.lastSent)
    }

    func testBackupIncludesJournalAndLegacyDecodes() throws {
        let printer = PrinterProfile(name: "P")
        var backup = LANternBackup(printers: [printer], selectedPrinter: printer.id, presets: [], queue: [], models: [], files: [], maintenance: [], costs: CostSettings(), inventory: Inventory())
        backup.library.record(PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m"))
        backup.photos = [.init(name: "frame.jpg", data: Data([1]))]
        let encoded = try JSONEncoder().encode(backup)
        let decoded = try JSONDecoder().decode(LANternBackup.self, from: encoded)
        XCTAssertEqual(decoded.library.history.count, 1); XCTAssertEqual(decoded.photos.count, 1)
        try decoded.validate()
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "photos"); object.removeValue(forKey: "library")
        let legacy = try JSONDecoder().decode(LANternBackup.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(legacy.photos.isEmpty); XCTAssertTrue(legacy.library.history.isEmpty)
    }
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

    func testLifecycleOnlyTracksConfirmedMatchingPrint() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.state = .submitted; record.sequenceID = "123"
        var status = PrinterStatus()
        status.apply(report: ["print": ["command": "project_file", "sequence_id": "123", "result": "SUCCESS", "subtask_name": "Other"]])
        record.apply(status)
        XCTAssertEqual(record.state, .accepted)
        status.apply(report: ["print": ["gcode_state": "RUNNING", "mc_percent": 50, "subtask_name": "Other"]])
        record.apply(status); XCTAssertNil(record.started)
        status.apply(report: ["print": ["gcode_state": "PREPARE", "subtask_name": "Cube"]])
        record.apply(status); XCTAssertEqual(record.state, .preparing); XCTAssertEqual(record.progress, 0)
        status.apply(report: ["print": ["gcode_state": "RUNNING", "mc_percent": 25, "subtask_name": "Cube"]])
        record.apply(status); XCTAssertEqual(record.state, .running); XCTAssertNotNil(record.started)
        status.apply(report: ["print": ["gcode_state": "PAUSE", "mc_percent": 20]])
        record.apply(status); XCTAssertEqual(record.progress, 25); XCTAssertEqual(record.state, .paused)
        status.apply(report: ["print": ["gcode_state": "FINISH"]])
        record.apply(status); XCTAssertEqual(record.state, .finished); XCTAssertEqual(record.progress, 100)
        XCTAssertNotNil(record.ended)
    }

    func testCommandAckDoesNotReusePreviousGcodeState() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.state = .submitted; record.sequenceID = "123"
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "RUNNING", "subtask_name": "Cube"]])
        status.apply(report: ["print": ["command": "project_file", "sequence_id": "123", "result": "SUCCESS"]])
        record.apply(status)
        XCTAssertEqual(record.state, .accepted)
        XCTAssertNil(record.started)
    }

    func testPartialProgressStillUpdatesAConfirmedPrint() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.state = .running; record.started = Date(); record.progress = 20
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "RUNNING", "subtask_name": "Cube"]])
        status.apply(report: ["print": ["mc_percent": 35]])
        record.apply(status)
        XCTAssertEqual(record.progress, 35)
    }

    func testRejectedTimeoutRetryAndInventoryCorrection() throws {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m", filaments: [use(100)])
        record.state = .submitted; record.sequenceID = "123"
        var status = PrinterStatus()
        status.apply(report: ["print": ["command": "project_file", "sequence_id": "123", "result": "FAIL", "reason": "bad file"]])
        record.apply(status); XCTAssertEqual(record.state, .rejected); XCTAssertEqual(record.reason, "bad file")
        record.retry(); XCTAssertNil(record.state); XCTAssertNil(record.sequenceID)
        record.state = .submitted; record.date = Date().addingTimeInterval(-60); record.timeout()
        XCTAssertEqual(record.state, .unconfirmed)
        record.retry(); record.state = .running; record.started = Date(); record.progress = 50
        var inv = Inventory()
        let spool = Spool(name: "PLA", material: "PLA", colorHex: "FFFFFF", slot: 0)
        inv.spools = [spool]; record.spoolIDs = [spool.id]
        inv.settle(&record); XCTAssertEqual(inv.spools[0].remainingGrams, 950)
        inv.assign(spool.id, toSlot: 3)
        record.usageOverride = [10]; inv.settle(&record); XCTAssertEqual(inv.spools[0].remainingGrams, 990)
        record.usageOverride = [0]; inv.settle(&record); XCTAssertEqual(inv.spools[0].remainingGrams, 1000)
        let encoded = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(PrintRecord.self, from: encoded)
        XCTAssertEqual(decoded, record)
    }

    func testPresetRoundTrip() throws {
        var preset = PrintPreset(name: "Fine PLA", material: "PLA", filament: "Bambu PLA Matte @BBL X1C",
                                 layerHeight: 0.12, infill: 20, supportsOn: true, supports: false)
        preset.options.timelapse = true
        let decoded = try JSONDecoder().decode(PrintPreset.self, from: JSONEncoder().encode(preset))
        XCTAssertEqual(preset, decoded)
    }

    func testJournalModelIdentityAndRecoveryRoundTrip() throws {
        var lib = Library()
        var a = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        a.state = .finished; a.modelID = "site:1"; a.preset = PrintPreset(name: "fine", material: "PLA", filament: "PLA")
        a.quality = .clog; a.captures = [.init(stage: "Start", photo: "frame.jpg")]
        lib.record(a)
        XCTAssertEqual(lib.successful(model: "site:1", title: "different")?.id, a.id)
        XCTAssertNil(lib.successful(model: "site:2", title: "different"))
        XCTAssertNil(lib.successful(model: "site:2", title: "Cube"))
        let copy = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        XCTAssertEqual(copy, lib)
        var b = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        b.state = .running; b.started = Date(); b.recoveryNote = "Disconnected"
        var status = PrinterStatus(); status.apply(report: ["print": ["gcode_state": "IDLE", "subtask_name": "Cube"]])
        b.apply(status); XCTAssertEqual(b.state, .unconfirmed)
        b.state = .running; b.recoveryNote = nil
        status.apply(report: ["print": ["gcode_state": "FINISH", "subtask_name": "Cube"]])
        b.reconcile(status); XCTAssertEqual(b.state, .finished)
    }

    func testPreflightFlagsGeometryNozzleAndExactShortfall() {
        var status = PrinterStatus(); status.nozzleDiameter = "0.6"; status.sdCard = false
        var inventory = Inventory()
        inventory.spools = [Spool(name: "Red", material: "PLA", colorHex: "FFFFFF", remainingGrams: 25, slot: 0)]
        let checks = PreflightCheck.checks(status: status, connected: true, fresh: true, plate: 1, selectedPlate: "Textured PEI Plate",
            slicedPlate: "Textured PEI Plate", nozzle: "0.4", outside: true, usage: [use(40)], mapping: [0], inventory: inventory)
        XCTAssertTrue(checks.contains { $0.title == "Nozzle mismatch" && $0.blocking })
        XCTAssertTrue(checks.contains { $0.title == "Printable area" && $0.blocking })
        XCTAssertTrue(checks.contains { $0.title == "SD card" && $0.blocking })
        XCTAssertTrue(checks.contains { $0.title == "Filament shortfall" && $0.detail.contains("15 g short") && !$0.blocking })
    }

    func testAMSInventorySyncIsStableAndPreservesManualNames() {
        let printer = UUID()
        var inv = Inventory()
        var status = PrinterStatus()
        status.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [
            ["id": "0", "tray_type": "PLA", "tray_color": "FF0000FF", "remain": 75, "tag_uid": "ABCD"],
            ["id": "1", "tray_type": "PETG", "tray_color": "0000FFFF", "remain": 50],
            ["id": "2", "tray_type": "", "remain": 0]
        ]]]]]])
        inv.syncDetected(status.ams.flatMap(\.trays), printer: printer)
        XCTAssertEqual(inv.spools.count, 2)
        XCTAssertEqual(inv.spools[0].remainingGrams, 750)
        let id = inv.spools[0].id
        inv.spools[0].name = "My red spool"
        inv.syncDetected(status.ams.flatMap(\.trays), printer: printer)
        XCTAssertEqual(inv.spools.count, 2)
        XCTAssertEqual(inv.spools[0].id, id)
        XCTAssertEqual(inv.spools[0].name, "My red spool")
        inv.spools[0].remainingGrams = 600
        inv.syncDetected(status.ams.flatMap(\.trays), printer: printer)
        XCTAssertEqual(inv.spools[0].remainingGrams, 600)
        status.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "tray_type": "", "remain": 0]]]]]]])
        inv.syncDetected(status.ams.flatMap(\.trays), printer: printer)
        XCTAssertNil(inv.spools[0].slot)
        XCTAssertEqual(inv.spools.count, 2)
    }

    func testRFIDSpoolMovesBetweenPrintersAndMergesDuplicates() {
        let p1 = UUID(), p2 = UUID()
        var inv = Inventory()
        var status = PrinterStatus()
        status.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [["id": "0", "tray_type": "PLA", "tray_color": "FF0000FF", "remain": 75, "tag_uid": "ABCD"]]]]]]])
        inv.syncDetected(status.ams.flatMap(\.trays), printer: p1)
        inv.syncDetected(status.ams.flatMap(\.trays), printer: p2)
        XCTAssertEqual(inv.spools.count, 1)
        XCTAssertEqual(inv.spools[0].printerID, p2)
        var duplicate = inv.spools[0]; duplicate.id = UUID(); duplicate.name = "Duplicate"; duplicate.slot = nil
        inv.spools.append(duplicate)
        XCTAssertEqual(inv.duplicates(inv.spools[0]).count, 1)
        inv.merge(duplicate.id, into: inv.spools[0].id)
        XCTAssertEqual(inv.spools.count, 1)
    }

    func testLiveAMSFieldsIncludeBrandWeightAndEmptyState() {
        var status = PrinterStatus()
        status.apply(report: ["print": ["ams": ["ams": [["id": "0", "tray": [
            ["id": "0", "state": 11, "tray_type": "PLA", "tray_sub_brands": "PLA Basic", "tray_weight": "250", "remain": 1],
            ["id": "1", "state": 0]
        ]]]]]])
        let trays = status.ams.flatMap(\.trays)
        XCTAssertEqual(trays[0].name, "PLA Basic")
        XCTAssertEqual(trays[0].spoolWeight, 250)
        XCTAssertEqual(trays[1].state, 0)
        var inv = Inventory(); inv.syncDetected(trays, printer: UUID())
        XCTAssertEqual(inv.spools.first?.totalGrams, 250)
    }

    func testSpoolCostUsesPurchasePriceAndFallback() {
        var inv = Inventory()
        var spool = Spool(name: "Red", material: "PLA", colorHex: "FF0000", totalGrams: 250)
        spool.price = 10
        inv.spools = [spool]
        XCTAssertEqual(inv.cost(grams: [100, 100], spoolIDs: [spool.id, nil], fallback: 20), 6)
    }

    func testReplacementCorrectionRetainsHistory() {
        var inv = Inventory()
        let p = UUID()
        var old = Spool(name: "Old", material: "PLA", colorHex: "FF0000")
        old.printerID = p; old.slot = 0
        var new = Spool(name: "New", material: "PETG", colorHex: "0000FF")
        new.printerID = p; new.slot = 0
        inv.spools = [old, new]
        inv.event(new.id, p, 0, "Detected")
        let replacement = SpoolReplacement(printer: p, slot: 0, old: old.id, new: new.id)
        inv.replacements = [replacement]
        inv.resolve(replacement, correction: true)
        XCTAssertEqual(inv.spools.count, 1)
        XCTAssertEqual(inv.spools[0].id, old.id)
        XCTAssertEqual(inv.spools[0].material, "PETG")
        XCTAssertEqual(inv.events[0].spool, old.id)
    }
}
