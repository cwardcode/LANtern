import XCTest
@testable import LANternKit

final class ModelDownloadTests: XCTestCase {
    func testSavesModelsAndAttachmentsButShowsPages() {
        XCTAssertTrue(ModelDownload.shouldSave(filename: "a.STL", mimeType: "text/plain", disposition: nil, canShow: true))
        XCTAssertTrue(ModelDownload.shouldSave(filename: "a", mimeType: "x", disposition: "Attachment; filename=a", canShow: true))
        XCTAssertFalse(ModelDownload.shouldSave(filename: "part.stl", mimeType: "text/html", disposition: nil, canShow: true))
        XCTAssertFalse(ModelDownload.shouldSave(filename: "photo.jpg", mimeType: "image/jpeg", disposition: nil, canShow: true))
    }

    func testZipChoicesAreParsed() {
        XCTAssertEqual(ProxyClient.zipChoices(#"{"detail":{"choose":["a.stl","b.3mf"]}}"#), ["a.stl", "b.3mf"])
        XCTAssertNil(ProxyClient.zipChoices(#"{"detail":"Unknown job"}"#))
    }

    func testDownloadStateRoundTrip() throws {
        var item = ModelDownloadItem(name: "cube.stl", title: "Cube", url: "https://example.com/cube", modelID: "site:1")
        item.progress = 0.5; item.bytes = 50; item.expected = 100
        let copy = try JSONDecoder().decode(ModelDownloadItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(copy, item)
        XCTAssertEqual(copy.label, "Downloading")
        item.state = .complete; item.savedModel = UUID()
        XCTAssertEqual(item.label, "Saved to local library")
    }

    func testRecoveryGuidanceNeverClaimsUnknownOutcome() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.started = Date(); record.progress = 42; record.lastLayer = 10; record.lastTotalLayers = 20
        var status = PrinterStatus()
        status.apply(report: ["print": ["gcode_state": "PAUSE", "subtask_name": "Cube"]])
        let paused = PrintRecovery.guidance(record, status: status, connected: true, fresh: true)
        XCTAssertTrue(paused.canReviewResume)
        XCTAssertTrue(paused.confirmed.contains("42%"))
        XCTAssertTrue(paused.steps.contains { $0.contains("physical state") })
        let stale = PrintRecovery.guidance(record, status: status, connected: true, fresh: false)
        XCTAssertFalse(stale.canReviewResume)
        XCTAssertTrue(stale.unknown.contains("unknown"))
    }

    func testAnalyticsExcludesUnstartedAndKeepsEstimates() {
        var a = PrintRecord(title: "A", source: "import", sdPath: "a", md5: "m")
        a.state = .finished; a.started = Date().addingTimeInterval(-3600); a.ended = Date(); a.estimatedSeconds = 1800
        var b = PrintRecord(title: "B", source: "import", sdPath: "b", md5: "m")
        b.state = .unconfirmed
        let stats = Analytics.summarize([a,b])
        XCTAssertEqual(stats.finished, 1); XCTAssertEqual(stats.hours, 1, accuracy: 0.01)
        XCTAssertEqual(stats.estimatedHours, 0.5, accuracy: 0.01); XCTAssertEqual(stats.rate, 1)
    }

    func testCustomFilamentAndSearchCache() throws {
        let data = Data(#"{"name":"My PLA","inherits":"Bambu PLA Basic","filament_type":["PLA"],"compatible_printers":["Bambu Lab X1 Carbon"],"nozzle_temperature":[220]}"#.utf8)
        let profile = try CustomFilament.parse(data, filename: "my.json")
        XCTAssertEqual(profile.parent, "Bambu PLA Basic")
        XCTAssertTrue(profile.matches("Bambu Lab X1 Carbon 0.4 nozzle"))
        XCTAssertFalse(profile.matches("Bambu Lab A1"))
        XCTAssertEqual(SearchCache.key("Cube", "popular", false), SearchCache.key("cube", "popular", false))
    }

    func testWorkspaceModelsRoundTrip() throws {
        let id = UUID()
        let event = PrinterEvent(printer: id, title: "MQTT connected")
        let reading = AMSReading(printer: id, unit: 0, humidity: 25, temperature: 26)
        let bundle = ModelBundle(model: UUID())
        XCTAssertEqual(try JSONDecoder().decode(PrinterEvent.self, from: JSONEncoder().encode(event)).title, event.title)
        XCTAssertEqual(try JSONDecoder().decode(AMSReading.self, from: JSONEncoder().encode(reading)).humidity, 25)
        XCTAssertEqual(try JSONDecoder().decode(ModelBundle.self, from: JSONEncoder().encode(bundle)).model, bundle.model)
    }

    func testPresetCompatibilityAndSpoolConfidence() throws {
        var preset = PrintPreset(name: "PLA", material: "PLA", filament: "PLA")
        preset.printerModel = "X1C"; preset.nozzle = "0.4"
        XCTAssertEqual(preset.warnings(machine: "A1", nozzle: "0.6").count, 2)
        XCTAssertTrue(preset.warnings(machine: "X1C", nozzle: "0.4").isEmpty)
        let copy = try JSONDecoder().decode(PrintPreset.self, from: JSONEncoder().encode(preset))
        XCTAssertEqual(copy, preset)
        var spool = Spool(name: "PLA", material: "PLA", colorHex: "FFFFFF")
        XCTAssertEqual(spool.weightConfidence, "Unverified estimate")
        spool.weightSource = "RFID"; XCTAssertTrue(spool.weightConfidence.contains("AMS-reported"))
        spool.manualWeight = true; XCTAssertEqual(spool.weightConfidence, "Manual weight")
    }

    func testHistoryFilterAndPresetConflicts() {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.state = .finished
        record.filaments = [FilamentUse(id: 0, type: "PETG", color: "FFFFFF", usedG: 10)]
        var filter = HistoryFilter(); filter.query = "cube"; filter.material = "petg"; filter.outcome = "finished"
        XCTAssertTrue(filter.matches(record))
        filter.outcome = "failed"; XCTAssertFalse(filter.matches(record))
        let a = PrintPreset(name: "A", material: "PLA", filament: "PLA", layerHeight: 0.2)
        let b = PrintPreset(name: "B", material: "PETG", filament: "PETG", layerHeight: 0.3)
        XCTAssertTrue(a.conflicts(with: b).contains { $0.contains("Layer height") })
    }

    func testPreflightCombinesMappingWarningsWithoutHidingBlockers() {
        let checks = PreflightCheck.combined([], mapping: ["Filament 1: selected AMS slot is empty.", "Filament 2: selected AMS slot is low (10%)."])
        XCTAssertEqual(checks.count, 2)
        XCTAssertTrue(checks[0].blocking)
        XCTAssertFalse(checks[1].blocking)
    }

    func testCostReportGroupsByModelAndMaterial() {
        var r = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m",
                            filaments: [FilamentUse(id: 0, type: "PLA", color: "FFFFFF", usedG: 100)])
        r.state = .finished; r.started = Date().addingTimeInterval(-3600); r.ended = Date(); r.progress = 100; r.cost = 5
        let models = CostReport.group([r], byMaterial: false, inventory: Inventory(), fallback: 20, electricity: CostSettings())
        XCTAssertEqual(models.first?.name, "Cube"); XCTAssertEqual(models.first?.cost, 5); XCTAssertEqual(models.first?.grams, 100)
        let materials = CostReport.group([r], byMaterial: true, inventory: Inventory(), fallback: 20, electricity: CostSettings())
        XCTAssertEqual(materials.first?.name, "PLA")
    }

    func testSavedHistoryFilterAndRecipeRoundTrip() throws {
        var filter = HistoryFilter(); filter.savedName = "Successful PLA"; filter.outcome = "finished"; filter.material = "PLA"
        XCTAssertEqual(try JSONDecoder().decode(HistoryFilter.self, from: JSONEncoder().encode(filter)), filter)
        var bundle = ModelBundle(model: UUID()); bundle.recipe = "Check plate and nozzle"
        XCTAssertEqual(try JSONDecoder().decode(ModelBundle.self, from: JSONEncoder().encode(bundle)).recipe, bundle.recipe)
        let legacy = Data(#"{"model":"00000000-0000-0000-0000-000000000001","notes":"old"}"#.utf8)
        let old = try JSONDecoder().decode(ModelBundle.self, from: legacy)
        XCTAssertEqual(old.notes, "old"); XCTAssertEqual(old.recipe, "")
    }

    func testModelWorkflowUsesIdentityAndKnownGoodFallback() {
        let model = LocalModel(name: "Cube", file: "cube.stl")
        var old = PrintRecord(date: Date().addingTimeInterval(-100), title: "Cube", source: "import", sdPath: "old", md5: "m")
        old.state = .finished; old.modelID = "local:\(model.id.uuidString)"
        var recent = PrintRecord(title: "Cube", source: "import", sdPath: "new", md5: "m")
        recent.state = .finished
        let unrelated = PrintRecord(title: "Cube", source: "marketplace", sdPath: "other", md5: "m")
        var explicit = unrelated; explicit.modelID = "other:1"
        XCTAssertEqual(ModelWorkflow.history(model, records: [old, recent, explicit]).map(\.id), [recent.id, old.id])
        XCTAssertEqual(ModelWorkflow.knownGood(model, records: [old, recent], baseline: old.id)?.id, old.id)
        XCTAssertEqual(ModelWorkflow.knownGood(model, records: [old, recent], baseline: nil)?.id, recent.id)
    }

    func testFirstLayerReviewDefaultsAndReset() throws {
        var record = PrintRecord(title: "Cube", source: "import", sdPath: "a", md5: "m")
        record.firstLayerPrompted = true; record.firstLayerReview = "Good"
        let decoded = try JSONDecoder().decode(PrintRecord.self, from: JSONEncoder().encode(record))
        XCTAssertTrue(decoded.firstLayerPrompted); XCTAssertEqual(decoded.firstLayerReview, "Good")
        record.retry(); XCTAssertFalse(record.firstLayerPrompted); XCTAssertNil(record.firstLayerReview)
        let legacy = Data(#"{"finished":true}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(AlertSettings.self, from: legacy).firstLayer)
    }
}
