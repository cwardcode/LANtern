import Foundation

public struct PrintRecord: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case submitted, accepted, preparing, running, paused, finished, failed, stopped, rejected, unconfirmed }
    public enum Quality: String, Codable, CaseIterable, Sendable { case good = "Great print", adhesion = "First-layer adhesion", stringing = "Stringing", warping = "Warping", clog = "Clog / buildup", other = "Other issue" }
    public struct Capture: Codable, Hashable, Identifiable, Sendable {
        public var id = UUID()
        public var stage: String
        public var photo: String
        public var date = Date()
        public init(stage: String, photo: String) { self.stage = stage; self.photo = photo }
    }
    public var id = UUID()
    public var date: Date
    public var title: String
    public var source: String          // provider name, "import" or "sd card"
    public var sdPath: String          // where the sliced file lives on the printer
    public var md5: String
    public var thumbnail: String?
    public var filaments: [FilamentUse]
    public var plate: Int?             // nil means plate 1
    public var state: State?
    public var started: Date?
    public var ended: Date?
    public var progress = 0
    public var reason: String?
    public var sequenceID: String?
    public var spoolIDs: [UUID?] = []
    public var deductedGrams: [Double] = []
    public var usageOverride: [Double]?
    public var preset: PrintPreset?
    public var mapping: [Int]?
    public var printerID: UUID?
    public var cost: Double?
    public var notes = ""
    public var uploadConfirmed = false
    public var photos: [String] = []
    public var modelID: String?
    public var quality: Quality?
    public var captures: [Capture] = []
    public var lastTelemetry: Date?
    public var recoveryNote: String?
    public var lastSent: Date?
    public var requestSent = false
    public var brokerAcknowledged = false
    public var lastLayer = 0
    public var lastTotalLayers = 0
    public var estimatedSeconds: Int?
    public var firstLayerReview: String?
    public var firstLayerPrompted = false

    enum CodingKeys: String, CodingKey {
        case id, date, title, source, sdPath, md5, thumbnail, filaments, plate, state, started, ended, progress, reason
        case sequenceID, spoolIDs, deductedGrams, usageOverride, preset, mapping, printerID, cost, notes, uploadConfirmed, photos, modelID, quality, captures, lastTelemetry, recoveryNote, lastSent, requestSent, brokerAcknowledged, lastLayer, lastTotalLayers, estimatedSeconds, firstLayerReview, firstLayerPrompted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); date = try c.decode(Date.self, forKey: .date)
        title = try c.decode(String.self, forKey: .title); source = try c.decode(String.self, forKey: .source)
        sdPath = try c.decode(String.self, forKey: .sdPath); md5 = try c.decode(String.self, forKey: .md5)
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        filaments = try c.decodeIfPresent([FilamentUse].self, forKey: .filaments) ?? []
        plate = try c.decodeIfPresent(Int.self, forKey: .plate); state = try c.decodeIfPresent(State.self, forKey: .state)
        started = try c.decodeIfPresent(Date.self, forKey: .started); ended = try c.decodeIfPresent(Date.self, forKey: .ended)
        progress = try c.decodeIfPresent(Int.self, forKey: .progress) ?? 0
        reason = try c.decodeIfPresent(String.self, forKey: .reason); sequenceID = try c.decodeIfPresent(String.self, forKey: .sequenceID)
        spoolIDs = try c.decodeIfPresent([UUID?].self, forKey: .spoolIDs) ?? []
        deductedGrams = try c.decodeIfPresent([Double].self, forKey: .deductedGrams) ?? []
        usageOverride = try c.decodeIfPresent([Double].self, forKey: .usageOverride)
        preset = try c.decodeIfPresent(PrintPreset.self, forKey: .preset); mapping = try c.decodeIfPresent([Int].self, forKey: .mapping)
        printerID = try c.decodeIfPresent(UUID.self, forKey: .printerID)
        cost = try c.decodeIfPresent(Double.self, forKey: .cost)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        uploadConfirmed = try c.decodeIfPresent(Bool.self, forKey: .uploadConfirmed) ?? false
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
        quality = try c.decodeIfPresent(Quality.self, forKey: .quality)
        captures = try c.decodeIfPresent([Capture].self, forKey: .captures) ?? []
        lastTelemetry = try c.decodeIfPresent(Date.self, forKey: .lastTelemetry)
        recoveryNote = try c.decodeIfPresent(String.self, forKey: .recoveryNote)
        lastSent = try c.decodeIfPresent(Date.self, forKey: .lastSent)
        requestSent = try c.decodeIfPresent(Bool.self, forKey: .requestSent) ?? (state != nil && state != .unconfirmed)
        brokerAcknowledged = try c.decodeIfPresent(Bool.self, forKey: .brokerAcknowledged) ?? false
        lastLayer = try c.decodeIfPresent(Int.self, forKey: .lastLayer) ?? 0
        lastTotalLayers = try c.decodeIfPresent(Int.self, forKey: .lastTotalLayers) ?? 0
        estimatedSeconds = try c.decodeIfPresent(Int.self, forKey: .estimatedSeconds)
        firstLayerReview = try c.decodeIfPresent(String.self, forKey: .firstLayerReview)
        firstLayerPrompted = try c.decodeIfPresent(Bool.self, forKey: .firstLayerPrompted) ?? false
    }

    public init(date: Date = Date(), title: String, source: String, sdPath: String, md5: String,
                thumbnail: String? = nil, filaments: [FilamentUse] = [], plate: Int? = nil) {
        self.date = date; self.title = title; self.source = source; self.sdPath = sdPath
        self.md5 = md5; self.thumbnail = thumbnail; self.filaments = filaments; self.plate = plate
    }

    public var stateLabel: String {
        switch state {
        case .submitted: return !requestSent ? "Upload confirmed; request not sent" : (brokerAcknowledged ? "Sent; waiting for printer" : "Request queued; waiting for MQTT")
        case .accepted: return "Accepted; waiting for printer"
        case .preparing: return "Preparing"
        case .running: return "Printing"
        case .paused: return "Paused"
        case .finished: return "Finished"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        case .rejected: return "Rejected"
        case .unconfirmed: return "Not confirmed"
        case nil: return "Earlier print"
        }
    }

    public var canRetry: Bool { state == .failed || state == .stopped || state == .rejected || state == .unconfirmed || state == nil }
    public var terminal: Bool { [.finished, .failed, .stopped, .rejected].contains(state) }
    public var usage: [Double] {
        usageOverride ?? filaments.map { $0.usedG * Double(progress) / 100 }
    }

    public mutating func apply(_ status: PrinterStatus, now: Date = Date()) {
        guard !terminal else { return }
        if status.telemetry { lastTelemetry = now }
        if status.layer > 0 { lastLayer = status.layer }
        if status.totalLayers > 0 { lastTotalLayers = status.totalLayers }
        if status.command == "project_file", let sequenceID, status.sequenceID == sequenceID, let result = status.commandResult {
            if ["SUCCESS", "OK", "0"].contains(result.uppercased()) {
                if state == .submitted { state = .accepted }
            } else if ["FAIL", "FAILED", "ERROR"].contains(result.uppercased()) || Int(result).map({ $0 != 0 }) == true {
                state = .rejected; reason = status.commandReason; ended = now
            }
        }
        if state == .rejected { return }
        if !status.jobName.isEmpty && status.jobName != title { return }
        if status.jobName.isEmpty && started == nil { return }
        if !status.stateReported {
            if started != nil && status.percentReported && status.percent >= progress { progress = min(100, max(0, status.percent)) }
            return
        }
        switch status.gcodeState {
        case "PREPARE", "RUNNING", "PAUSE":
            if started == nil { started = now }
            if status.percentReported && status.percent >= progress { progress = min(100, max(0, status.percent)) }
            state = status.gcodeState == "PREPARE" ? .preparing : (status.gcodeState == "PAUSE" ? .paused : .running)
        case "FINISH" where started != nil:
            state = .finished; progress = 100; ended = now
        case "FAILED" where started != nil:
            state = .failed; ended = now
            if reason == nil {
                reason = status.stageName ?? status.printError.flatMap { $0 == 0 ? nil : String(format: "Printer error: 0x%08X", $0) }
            }
        case "IDLE" where started != nil:
            if recoveryNote != nil { state = .unconfirmed; ended = now }
            else { state = .stopped; ended = now }
        default: break
        }
    }

    public mutating func reconcile(_ state: PrinterStatus, now: Date = Date()) {
        guard !terminal, started != nil, !state.jobName.isEmpty, state.jobName == title else { return }
        if state.gcodeState == "FINISH" || state.gcodeState == "FAILED" {
            if state.gcodeState == "FINISH" { self.state = .finished; progress = 100 } else { self.state = .failed }
            ended = now
        }
    }

    public mutating func timeout(now: Date = Date()) {
        if state == .submitted || state == .accepted, now.timeIntervalSince(lastSent ?? date) >= 30 {
            state = .unconfirmed
        }
    }

    public func sameAttempt(as other: PrintRecord) -> Bool {
        printerID == other.printerID && sdPath == other.sdPath && md5 == other.md5 && (plate ?? 1) == (other.plate ?? 1)
    }

    public mutating func retry() {
        id = UUID(); date = Date(); state = nil; started = nil; ended = nil; progress = 0
        reason = nil; sequenceID = nil; deductedGrams = []; usageOverride = nil
        quality = nil; captures = []; photos = []; notes = ""; lastTelemetry = nil; recoveryNote = nil
        lastSent = nil; requestSent = false
        brokerAcknowledged = false
        lastLayer = 0; lastTotalLayers = 0
        estimatedSeconds = nil; firstLayerReview = nil; firstLayerPrompted = false
    }
}

public struct PrintPreset: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var material: String
    public var filament: String
    public var layerHeight: Double
    public var infill: Double
    public var supportsOn: Bool
    public var supports: Bool
    public var bedType: String
    public var options: PrinterCommand.PrintOptions
    public var advanced: [String: String] = [:]
    public var printerModel = ""
    public var nozzle = ""

    public init(name: String, material: String, filament: String, layerHeight: Double = 0, infill: Double = 0,
                supportsOn: Bool = false, supports: Bool = false, bedType: String = "Textured PEI Plate",
                options: PrinterCommand.PrintOptions = .init()) {
        self.name = name; self.material = material; self.filament = filament
        self.layerHeight = layerHeight; self.infill = infill; self.supportsOn = supportsOn
        self.supports = supports; self.bedType = bedType; self.options = options
    }

    enum CodingKeys: String, CodingKey { case id, name, material, filament, layerHeight, infill, supportsOn, supports, bedType, options, advanced, printerModel, nozzle }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name); material = try c.decode(String.self, forKey: .material)
        filament = try c.decode(String.self, forKey: .filament)
        layerHeight = try c.decode(Double.self, forKey: .layerHeight); infill = try c.decode(Double.self, forKey: .infill)
        supportsOn = try c.decode(Bool.self, forKey: .supportsOn); supports = try c.decode(Bool.self, forKey: .supports)
        bedType = try c.decode(String.self, forKey: .bedType); options = try c.decode(PrinterCommand.PrintOptions.self, forKey: .options)
        advanced = try c.decodeIfPresent([String: String].self, forKey: .advanced) ?? [:]
        printerModel = try c.decodeIfPresent(String.self, forKey: .printerModel) ?? ""
        nozzle = try c.decodeIfPresent(String.self, forKey: .nozzle) ?? ""
    }

    public func warnings(machine: String, nozzle: String) -> [String] {
        var out: [String] = []
        if !printerModel.isEmpty && !machine.isEmpty && printerModel != machine { out.append("Preset was saved for \(printerModel), not \(machine).") }
        if !self.nozzle.isEmpty && !nozzle.isEmpty && self.nozzle != nozzle { out.append("Preset nozzle is \(self.nozzle) mm; printer reports \(nozzle) mm.") }
        return out
    }
    public func conflicts(with other: PrintPreset) -> [String] {
        var out: [String] = []
        if material != other.material { out.append("Material: \(other.material) → \(material)") }
        if filament != other.filament { out.append("Filament: \(other.filament) → \(filament)") }
        if layerHeight > 0 && layerHeight != other.layerHeight { out.append("Layer height: \(other.layerHeight) → \(layerHeight)") }
        if infill > 0 && infill != other.infill { out.append("Infill: \(other.infill) → \(infill)") }
        if supportsOn && (!other.supportsOn || supports != other.supports) { out.append("Supports: \(supports ? "on" : "off")") }
        if bedType != other.bedType { out.append("Build plate: \(other.bedType) → \(bedType)") }
        for key in advanced.keys.sorted() where advanced[key] != other.advanced[key] { out.append("\(key): \(other.advanced[key] ?? "default") → \(advanced[key] ?? "default")") }
        return out
    }
}

/// Favourites and print history, persisted as JSON.
public struct Library: Codable, Equatable, Sendable {
    public var favorites: [ModelSummary] = []
    public var history: [PrintRecord] = []
    public static let historyLimit = 200

    public init() {}

    public func isFavorite(_ m: ModelSummary) -> Bool { favorites.contains { $0.provider == m.provider && $0.id == m.id } }

    public mutating func toggleFavorite(_ m: ModelSummary) {
        if isFavorite(m) { favorites.removeAll { $0.provider == m.provider && $0.id == m.id } }
        else { favorites.insert(m, at: 0) }
    }

    public mutating func record(_ r: PrintRecord) {
        if let i = history.firstIndex(where: { $0.id == r.id }) { history[i] = r }
        else {
            if r.state == nil { history.removeAll { $0.state == nil && $0.sdPath == r.sdPath && $0.md5 == r.md5 && ($0.plate ?? 1) == (r.plate ?? 1) } }
            history.insert(r, at: 0)
        }
        if history.count > Self.historyLimit {
            for i in history.indices.reversed() where history.count > Self.historyLimit && (history[i].terminal || history[i].state == nil) { history.remove(at: i) }
            if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        }
    }

    public mutating func update(_ r: PrintRecord) { record(r) }
    public func successful(model: String?, title: String, printer: UUID? = nil) -> PrintRecord? {
        func eligible(_ r: PrintRecord) -> Bool { r.state == .finished && r.preset != nil && (printer == nil || r.printerID == printer) }
        if let model, let record = history.first(where: { $0.modelID == model && eligible($0) }) { return record }
        return history.first { $0.title == title && eligible($0) && (model == nil || $0.modelID == nil) }
    }
}

public struct Spool: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var material: String
    public var colorHex: String
    public var totalGrams: Double
    public var remainingGrams: Double
    public var slot: Int?              // global AMS slot it is loaded in, if any
    public var printerID: UUID?              // global AMS slot it is loaded in, if any
    public var tagUID: String = ""
    public var trayUUID: String = ""
    public var detectedMaterial: String = ""
    public var detectedColor: String = ""
    public var autoDetected = false
    public var lastReportedRemain: Int?
    public var profile: String = ""
    public var kValue: Double?
    public var manualWeight = false
    public var vendor = ""
    public var price: Double?
    public var purchased: Date?
    public var archived = false
    public var lastSeen: Date?
    public var reorderThreshold = 0.0
    public var weightSource = ""
    public var weightUpdated: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, material, colorHex, totalGrams, remainingGrams, slot, printerID, tagUID, trayUUID,
             detectedMaterial, detectedColor, autoDetected, lastReportedRemain, profile, kValue, manualWeight,
             vendor, price, purchased, archived, lastSeen, reorderThreshold, weightSource, weightUpdated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name); material = try c.decode(String.self, forKey: .material)
        colorHex = try c.decode(String.self, forKey: .colorHex); totalGrams = try c.decode(Double.self, forKey: .totalGrams)
        remainingGrams = try c.decode(Double.self, forKey: .remainingGrams); slot = try c.decodeIfPresent(Int.self, forKey: .slot)
        printerID = try c.decodeIfPresent(UUID.self, forKey: .printerID); tagUID = try c.decodeIfPresent(String.self, forKey: .tagUID) ?? ""
        trayUUID = try c.decodeIfPresent(String.self, forKey: .trayUUID) ?? ""
        detectedMaterial = try c.decodeIfPresent(String.self, forKey: .detectedMaterial) ?? ""
        detectedColor = try c.decodeIfPresent(String.self, forKey: .detectedColor) ?? ""
        autoDetected = try c.decodeIfPresent(Bool.self, forKey: .autoDetected) ?? false
        lastReportedRemain = try c.decodeIfPresent(Int.self, forKey: .lastReportedRemain)
        profile = try c.decodeIfPresent(String.self, forKey: .profile) ?? ""
        kValue = try c.decodeIfPresent(Double.self, forKey: .kValue)
        manualWeight = try c.decodeIfPresent(Bool.self, forKey: .manualWeight) ?? false
        vendor = try c.decodeIfPresent(String.self, forKey: .vendor) ?? ""
        price = try c.decodeIfPresent(Double.self, forKey: .price)
        purchased = try c.decodeIfPresent(Date.self, forKey: .purchased)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        lastSeen = try c.decodeIfPresent(Date.self, forKey: .lastSeen)
        reorderThreshold = try c.decodeIfPresent(Double.self, forKey: .reorderThreshold) ?? 0
        weightSource = try c.decodeIfPresent(String.self, forKey: .weightSource) ?? ""
        weightUpdated = try c.decodeIfPresent(Date.self, forKey: .weightUpdated)
    }

    public init(name: String, material: String, colorHex: String, totalGrams: Double = 1000,
                remainingGrams: Double? = nil, slot: Int? = nil) {
        self.name = name; self.material = material; self.colorHex = colorHex
        self.totalGrams = totalGrams; self.remainingGrams = remainingGrams ?? totalGrams; self.slot = slot
    }

    public var fraction: Double { totalGrams > 0 ? max(0, min(1, remainingGrams / totalGrams)) : 0 }
    public var weightConfidence: String {
        if manualWeight { return "Manual weight" }
        if weightSource == "RFID" { return "AMS-reported percentage; not a scale measurement" }
        if weightSource == "usage" { return "Local estimate from print progress" }
        return "Unverified estimate"
    }
    public var confidenceShort: String {
        if manualWeight { return "Manual" }
        if weightSource == "RFID" { return "AMS estimate" }
        if weightSource == "usage" { return "Usage estimate" }
        return "Unverified"
    }

    public func matches(_ tray: AMSTray) -> Bool {
        if !tagUID.isEmpty && !tray.tagUID.isEmpty { return tagUID == tray.tagUID }
        if !trayUUID.isEmpty && !tray.trayUUID.isEmpty { return trayUUID == tray.trayUUID }
        return material.caseInsensitiveCompare(tray.type) == .orderedSame &&
            colorHex.caseInsensitiveCompare(tray.colorHex) == .orderedSame
    }
}

public struct SpoolEvent: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var spool: UUID
    public var printer: UUID?
    public var slot: Int?
    public var date = Date()
    public var action: String
    public init(spool: UUID, printer: UUID?, slot: Int?, action: String) {
        self.spool = spool; self.printer = printer; self.slot = slot; self.action = action
    }
}

public struct SpoolReplacement: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var printer: UUID
    public var slot: Int
    public var old: UUID
    public var new: UUID
    public init(printer: UUID, slot: Int, old: UUID, new: UUID) {
        self.printer = printer; self.slot = slot; self.old = old; self.new = new
    }
}

/// Spool inventory with weight tracking; usage is deducted when a print starts.
public struct Inventory: Codable, Equatable, Sendable {
    public var spools: [Spool] = []
    public var lowThresholdGrams = 100.0
    public var events: [SpoolEvent] = []
    public var replacements: [SpoolReplacement] = []

    enum CodingKeys: String, CodingKey { case spools, lowThresholdGrams, events, replacements }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spools = try c.decodeIfPresent([Spool].self, forKey: .spools) ?? []
        lowThresholdGrams = try c.decodeIfPresent(Double.self, forKey: .lowThresholdGrams) ?? 100
        events = try c.decodeIfPresent([SpoolEvent].self, forKey: .events) ?? []
        replacements = try c.decodeIfPresent([SpoolReplacement].self, forKey: .replacements) ?? []
    }

    public init() {}

    public func spool(inSlot slot: Int) -> Spool? { spools.first { $0.slot == slot } }

    public func cost(grams: [Double], spoolIDs: [UUID?], fallback: Double) -> Double {
        zip(grams, spoolIDs).reduce(0) { total, pair in
            let (grams, id) = pair
            let spool = id.flatMap { id in spools.first { $0.id == id } }
            let rate = spool.flatMap { s in s.price.map { s.totalGrams > 0 ? $0 / s.totalGrams : 0 } } ?? fallback / 1000
            return total + max(0, grams) * rate
        }
    }

    public mutating func syncDetected(_ trays: [AMSTray], printer: UUID) {
        for tray in trays where tray.supportsLegacyMapping || tray.id == PrinterCommand.externalSpool {
            if tray.type.isEmpty {
                for i in spools.indices where spools[i].autoDetected && spools[i].printerID == printer && spools[i].slot == tray.id {
                    spools[i].slot = nil
                    event(spools[i].id, printer, tray.id, "Slot emptied")
                }
                if let existing = spools.first(where: { $0.printerID == printer && $0.slot == tray.id }),
                   existing.archived && existing.matches(tray) { continue }
                continue
            }
            let identities = spools.indices.filter {
                (!spools[$0].tagUID.isEmpty && spools[$0].tagUID == tray.tagUID) ||
                (!spools[$0].trayUUID.isEmpty && spools[$0].trayUUID == tray.trayUUID)
            }
            if identities.count > 1 && !identities.contains(where: { spools[$0].printerID == printer && spools[$0].slot == tray.id }) { continue }
            let identity = identities.first(where: { spools[$0].printerID == printer && spools[$0].slot == tray.id }) ?? identities.first
            let found = identity ?? spools.firstIndex(where: {
                guard $0.printerID == printer || $0.printerID == nil else { return false }
                if !$0.tagUID.isEmpty && !tray.tagUID.isEmpty && $0.tagUID != tray.tagUID { return false }
                if !$0.trayUUID.isEmpty && !tray.trayUUID.isEmpty && $0.trayUUID != tray.trayUUID { return false }
                return $0.slot == tray.id && $0.matches(tray)
            }) ?? spools.firstIndex(where: { $0.printerID == printer && $0.slot == nil && $0.autoDetected &&
                ($0.tagUID.isEmpty || tray.tagUID.isEmpty) && ($0.trayUUID.isEmpty || tray.trayUUID.isEmpty) && $0.matches(tray) })
            let index: Int
            if let found { index = found }
            else {
                var spool = Spool(name: tray.name.isEmpty ? tray.type : tray.name, material: tray.type, colorHex: tray.colorHex)
                spool.printerID = printer; spool.autoDetected = true
                spools.append(spool); index = spools.count - 1
            }
            for i in spools.indices where i != index && spools[i].printerID == printer && spools[i].slot == tray.id {
                if !spools[i].matches(tray) && !spools[i].archived &&
                    !replacements.contains(where: { $0.printer == printer && $0.slot == tray.id && $0.old == spools[i].id && $0.new == spools[index].id }) {
                    replacements.append(SpoolReplacement(printer: printer, slot: tray.id, old: spools[i].id, new: spools[index].id))
                }
                spools[i].slot = nil
                event(spools[i].id, printer, tray.id, "Replaced in slot")
            }
            if spools[index].slot != tray.id || spools[index].printerID != printer {
                event(spools[index].id, printer, tray.id, "Loaded in slot")
            }
            spools[index].printerID = printer; spools[index].slot = tray.id
            if spools[index].lastSeen.map({ Date().timeIntervalSince($0) > 60 }) ?? true { spools[index].lastSeen = Date() }
            if !tray.tagUID.isEmpty { spools[index].tagUID = tray.tagUID }
            if !tray.trayUUID.isEmpty { spools[index].trayUUID = tray.trayUUID }
            spools[index].detectedMaterial = tray.type; spools[index].detectedColor = tray.colorHex
            if spools[index].autoDetected, let weight = tray.spoolWeight, weight > 0 {
                if spools[index].totalGrams != weight {
                    let fraction = spools[index].totalGrams > 0 ? spools[index].remainingGrams / spools[index].totalGrams : 1
                    spools[index].totalGrams = weight
                    if spools[index].lastReportedRemain == nil && !spools[index].manualWeight { spools[index].remainingGrams = weight * fraction }
                }
            }
            if spools[index].kValue == nil { spools[index].kValue = tray.kValue }
            if tray.remain >= 0 && spools[index].lastReportedRemain != tray.remain {
                if spools[index].autoDetected && !spools[index].manualWeight {
                    spools[index].remainingGrams = spools[index].totalGrams * Double(tray.remain) / 100
                    spools[index].weightSource = "RFID"; spools[index].weightUpdated = Date()
                }
                spools[index].lastReportedRemain = tray.remain
            }
        }
    }

        public mutating func event(_ spool: UUID, _ printer: UUID?, _ slot: Int?, _ action: String) {
            events.insert(SpoolEvent(spool: spool, printer: printer, slot: slot, action: action), at: 0)
            if events.count > 500 { events.removeLast(events.count - 500) }
        }

        public mutating func resolve(_ replacement: SpoolReplacement, correction: Bool) {
            if correction, let old = spools.firstIndex(where: { $0.id == replacement.old }),
               let new = spools.firstIndex(where: { $0.id == replacement.new }) {
                spools[old].material = spools[new].material; spools[old].colorHex = spools[new].colorHex
                spools[old].tagUID = spools[new].tagUID; spools[old].trayUUID = spools[new].trayUUID
                spools[old].slot = spools[new].slot; spools[old].printerID = spools[new].printerID
                merge(replacement.new, into: replacement.old)
            }

            replacements.removeAll { $0.id == replacement.id }
        }

        public func mergePreview(_ source: UUID, into target: UUID) -> String {
            guard let a = spools.first(where: { $0.id == source }), let b = spools.first(where: { $0.id == target }) else { return "" }
            return "\(a.name) will be removed; its history will move to \(b.name). The target's remaining weight is retained."
        }

        public mutating func merge(_ source: UUID, into target: UUID) {
            guard source != target, let from = spools.firstIndex(where: { $0.id == source }),
                  let to = spools.firstIndex(where: { $0.id == target }) else { return }
            if spools[to].tagUID.isEmpty { spools[to].tagUID = spools[from].tagUID }
            if spools[to].trayUUID.isEmpty { spools[to].trayUUID = spools[from].trayUUID }
            if spools[to].slot == nil { spools[to].slot = spools[from].slot; spools[to].printerID = spools[from].printerID }
            if spools[to].profile.isEmpty { spools[to].profile = spools[from].profile }
            for i in events.indices where events[i].spool == source { events[i].spool = target }
            event(target, spools[to].printerID, spools[to].slot, "Merged \(spools[from].name) and its history")
            spools.remove(at: from)
        }

        public func duplicates(_ spool: Spool) -> [Spool] {
            spools.filter { other in
                other.id != spool.id &&
                ((!spool.tagUID.isEmpty && spool.tagUID == other.tagUID) ||
                 (!spool.trayUUID.isEmpty && spool.trayUUID == other.trayUUID) ||
                 (spool.tagUID.isEmpty && other.tagUID.isEmpty && spool.trayUUID.isEmpty && other.trayUUID.isEmpty &&
                  spool.material.caseInsensitiveCompare(other.material) == .orderedSame &&
                  spool.colorHex.caseInsensitiveCompare(other.colorHex) == .orderedSame))
            }
        }

    public mutating func assign(_ id: UUID, toSlot slot: Int?) {
        if let slot { for i in spools.indices where spools[i].slot == slot { spools[i].slot = nil } }
        if let i = spools.firstIndex(where: { $0.id == id }) { spools[i].slot = slot }
    }

    /// Deduct `grams` used by each filament from the spool loaded in the mapped slot.
    public mutating func deduct(usage: [FilamentUse], mapping: [Int]) {
        for (use, slot) in zip(usage, mapping) {
            guard let i = spools.firstIndex(where: { $0.slot == slot }) else { continue }
            spools[i].remainingGrams = max(0, spools[i].remainingGrams - use.usedG)
        }
    }

    public mutating func settle(_ record: inout PrintRecord) {
        let target = record.usage
        for i in record.filaments.indices {
            let old = record.deductedGrams.indices.contains(i) ? record.deductedGrams[i] : 0
            let value = max(0, target[i])
            if record.spoolIDs.indices.contains(i), let id = record.spoolIDs[i],
               let spool = spools.firstIndex(where: { $0.id == id }) {
                spools[spool].remainingGrams = max(0, min(spools[spool].totalGrams, spools[spool].remainingGrams - (value - old)))
                if !spools[spool].manualWeight && value != old { spools[spool].weightSource = "usage"; spools[spool].weightUpdated = Date() }
            }
            if record.deductedGrams.count <= i { record.deductedGrams.append(contentsOf: repeatElement(0, count: i + 1 - record.deductedGrams.count)) }
            record.deductedGrams[i] = value
        }
    }

    public var lowSpools: [Spool] { spools.filter { $0.remainingGrams <= lowThresholdGrams } }

    /// True when a spool can't cover the grams a print needs.
    public func shortfalls(usage: [FilamentUse], mapping: [Int]) -> [Spool] {
        zip(usage, mapping).compactMap { use, slot in
            guard let s = spool(inSlot: slot), s.remainingGrams < use.usedG else { return nil }
            return s
        }
    }

        public func backupOptions(for spool: Spool) -> [Spool] {
            spools.filter { $0.id != spool.id && $0.slot != nil && $0.remainingGrams > 0 &&
                $0.material.caseInsensitiveCompare(spool.material) == .orderedSame }.sorted {
                    if ($0.colorHex == spool.colorHex) != ($1.colorHex == spool.colorHex) { return $0.colorHex == spool.colorHex }
                    return $0.remainingGrams > $1.remainingGrams
                }
    }
}

public struct JSONFile<T: Codable> {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    public func load(default value: T) -> T {
        do { return try loadChecked(default: value) }
        catch { NSLog("LANtern: couldn't load %@: %@", url.lastPathComponent, String(describing: error)); return value }
    }

    public func save(_ value: T) {
        do { try saveChecked(value) }
        catch { NSLog("LANtern: couldn't save %@: %@", url.lastPathComponent, String(describing: error)) }
    }

    public func loadChecked(default value: T) throws -> T {
        guard FileManager.default.fileExists(atPath: url.path) else { return value }
        let data = try Data(contentsOf: url)
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            let copy = url.appendingPathExtension("corrupt")
            if !FileManager.default.fileExists(atPath: copy.path) { try data.write(to: copy, options: .atomic) }
            throw error
        }
    }

    public func saveChecked(_ value: T) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(value)
        if FileManager.default.fileExists(atPath: url.path) {
            let old = try Data(contentsOf: url)
            do { _ = try JSONDecoder().decode(T.self, from: old) }
            catch { throw StorageError.corrupt(url.lastPathComponent) }
            try old.write(to: url.appendingPathExtension("previous"), options: .atomic)
        }
        try data.write(to: url, options: .atomic)
    }

    public func recover(_ value: T) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            let old = try Data(contentsOf: url)
            let copy = url.appendingPathExtension("corrupt")
            if !FileManager.default.fileExists(atPath: copy.path) { try old.write(to: copy, options: .atomic) }
        }
        let data = try JSONEncoder().encode(value)
        try data.write(to: url, options: .atomic)
    }

    public enum StorageError: LocalizedError {
        case corrupt(String)
        public var errorDescription: String? {
            if case let .corrupt(file) = self { return "\(file) is corrupt. The original is preserved; restore a backup before overwriting it." }
            return nil
        }
    }
}
