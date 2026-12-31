import XCTest
@testable import LANternKit

final class FleetTests: XCTestCase {
    func testFleetAndQueueModelsRoundTrip() throws {
        let p = PrinterProfile(name: "Second", ip: "192.168.1.8", serial: "S")
        let item = QueueItem(printerID: p.id, title: "Cube", file: "model", plate: 2)
        let decoded = try JSONDecoder().decode(QueueItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(item, decoded)
        XCTAssertEqual(item.printerID, p.id)
        let m = Maintenance(printerID: p.id, name: "Clean plate", intervalDays: 7)
        XCTAssertTrue(m.due())
        var done = m; done.last = Date()
        XCTAssertFalse(done.due())
    }

    func testRunoutAlternativesMatchMaterialAndPreferColor() {
        func tray(_ id: Int, _ type: String, _ color: String, _ remain: Int) -> AMSTray {
            AMSTray(id: id, amsId: 0, trayId: id, type: type, colorHex: color, remain: remain, infoIdx: "", tempMin: 0, tempMax: 0)
        }
        var status = PrinterStatus()
        status.ams = [AMSUnit(id: 0, humidity: 0, humidityPercent: nil, temperature: nil,
                              trays: [tray(0, "PLA", "FF0000", 0), tray(1, "PLA", "0000FF", 80),
                                      tray(2, "PLA", "FF0000", 50), tray(3, "PETG", "FF0000", 90)])]
        XCTAssertEqual(Runout.alternatives(0, status: status).map(\.id), [2, 1])
    }

    func testCostEstimate() {
        var costs = CostSettings()
        costs.filamentPerKg = 20; costs.electricityPerKWh = 0.3; costs.watts = 200
        XCTAssertEqual(costs.estimate(grams: 100, seconds: 3600), 2.06, accuracy: 0.001)
    }

    func testBackupSanitizesURLAndValidatesFiles() throws {
        let p = PrinterProfile(name: "P", ip: "192.168.1.8", proxyURL: "http://user:pass@host:8787?token=secret")
        XCTAssertEqual(LANternBackup.sanitizedURL(p.proxyURL), "http://host:8787")
        let model = LocalModel(name: "Cube", file: "cube.stl")
        let backup = LANternBackup(printers: [p], selectedPrinter: p.id, presets: [], queue: [], models: [model],
                                   files: [.init(name: "cube.stl", data: Data("solid".utf8))], maintenance: [], costs: CostSettings(), inventory: Inventory())
        XCTAssertNoThrow(try backup.validate())
        let decoded = try JSONDecoder().decode(LANternBackup.self, from: JSONEncoder().encode(backup))
        XCTAssertEqual(decoded.files.first?.data, Data("solid".utf8))
    }

    func testMappingBlocksEmptyMissingAndIncompatible() {
        var status = PrinterStatus()
        status.ams = [AMSUnit(id: 0, humidity: 0, humidityPercent: nil, temperature: nil, trays: [
            AMSTray(id: 0, amsId: 0, trayId: 0, type: "PLA", colorHex: "FFFFFF", remain: 0, infoIdx: "", tempMin: 0, tempMax: 0),
            AMSTray(id: 1, amsId: 0, trayId: 1, type: "PETG", colorHex: "FFFFFF", remain: 80, infoIdx: "", tempMin: 0, tempMax: 0),
        ])]
        let use = FilamentUse(id: 1, type: "PLA", color: "FFFFFF", usedG: 10)
        XCTAssertTrue(MappingSafety.blocking(MappingSafety.issues([use], mapping: [0], status: status)))
        XCTAssertTrue(MappingSafety.blocking(MappingSafety.issues([use], mapping: [1], status: status)))
        XCTAssertTrue(MappingSafety.blocking(MappingSafety.issues([use], mapping: [2], status: status)))
        XCTAssertFalse(MappingSafety.blocking(MappingSafety.issues([use], mapping: [254], status: status)))
    }

    func testPrinterFirmwareStatus() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["version": "01.12.01.00", "ams": ["version": "02.00", "ams": [["id": "128"]]]]])
        XCTAssertEqual(s.firmware, "01.12.01.00")
        XCTAssertEqual(s.amsTypes, [128])
    }

    func testNonzeroPrinterReplyIsRejected() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.state = .submitted; record.sequenceID = "123"
        var status = PrinterStatus()
        status.apply(report: ["print": ["command": "project_file", "sequence_id": "123", "result": 42, "reason": "Rejected"]])
        record.apply(status)
        XCTAssertEqual(record.state, .rejected)
        XCTAssertEqual(record.reason, "Rejected")
    }

    func testDryingCapabilityAndCommand() {
        var s = PrinterStatus()
        s.apply(report: ["print": ["fun2": "20", "ams": ["ams": [["id": "128", "info": "10002004", "dry_time": 45]]]]])
        XCTAssertTrue(s.remoteDrying)
        XCTAssertEqual(s.amsHardware[128], "AMS-HT")
        XCTAssertEqual(s.drying[128], 45)
        let cmd = PrinterCommand.amsDrying(amsId: 128, filament: "PLA", temperature: 45, hours: 2)["print"] as? [String: Any]
        XCTAssertEqual(cmd?["duration"] as? Int, 2)
        XCTAssertEqual(cmd?["temp"] as? Int, 45)
    }

    func testFirmwareVersionGateAndMQTTCommand() {
        XCTAssertTrue(Firmware.mqttAvailable("01.08.04.00"))
        XCTAssertFalse(Firmware.mqttAvailable("01.08.05.00"))
        XCTAssertFalse(Firmware.mqttAvailable("01.12.01.00"))
        XCTAssertFalse(Firmware.mqttAvailable(""))
        XCTAssertTrue(Firmware.offlineAvailable("01.08.02.00"))
        XCTAssertFalse(Firmware.offlineAvailable("01.08.01.00"))
        let cmd = PrinterCommand.firmwareMQTT(sequence: "123")["upgrade"] as? [String: Any]
        XCTAssertEqual(cmd?["command"] as? String, "upgrade_history")
        XCTAssertEqual(cmd?["sequence_id"] as? String, "123")
    }
}
