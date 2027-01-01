import Foundation

public struct PrinterProfile: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var ip: String
    public var serial: String
    public var proxyURL: String
    public var machine: String
    public init(name: String = "Printer", ip: String = "", serial: String = "", proxyURL: String = "http://homeassistant.local:8787",
                machine: String = "Bambu Lab X1 Carbon 0.4 nozzle") {
        self.name = name; self.ip = ip; self.serial = serial; self.proxyURL = proxyURL; self.machine = machine
    }
    public var display: String { name.isEmpty ? (ip.isEmpty ? "Printer" : ip) : name }
}

public struct QueueItem: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var printerID: UUID
    public var title: String
    public var file: String
    public var plate: Int
    public var note: String
    public var added = Date()
    public init(printerID: UUID, title: String, file: String, plate: Int = 1, note: String = "") {
        self.printerID = printerID; self.title = title; self.file = file; self.plate = plate; self.note = note
    }
}

public struct LocalModel: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var file: String
    public var tags: [String] = []
    public var notes = ""
    public var added = Date()
    public init(name: String, file: String) { self.name = name; self.file = file }
}

public struct Maintenance: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var printerID: UUID
    public var name: String
    public var intervalDays: Int
    public var last: Date?
    public var hoursThreshold = 0.0
    public var gramsThreshold = 0.0
    public var hoursAtReset = 0.0
    public var gramsAtReset = 0.0
    public init(printerID: UUID, name: String, intervalDays: Int) {
        self.printerID = printerID; self.name = name; self.intervalDays = intervalDays
    }
    enum CodingKeys: String, CodingKey { case id, printerID, name, intervalDays, last, hoursThreshold, gramsThreshold, hoursAtReset, gramsAtReset }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(); printerID = try c.decode(UUID.self, forKey: .printerID)
        name = try c.decode(String.self, forKey: .name); intervalDays = try c.decode(Int.self, forKey: .intervalDays)
        last = try c.decodeIfPresent(Date.self, forKey: .last)
        hoursThreshold = try c.decodeIfPresent(Double.self, forKey: .hoursThreshold) ?? 0
        gramsThreshold = try c.decodeIfPresent(Double.self, forKey: .gramsThreshold) ?? 0
        hoursAtReset = try c.decodeIfPresent(Double.self, forKey: .hoursAtReset) ?? 0
        gramsAtReset = try c.decodeIfPresent(Double.self, forKey: .gramsAtReset) ?? 0
    }
    public func due(_ now: Date = Date()) -> Bool { last.map { now.timeIntervalSince($0) >= Double(intervalDays) * 86400 } ?? true }
    public func usageDue(hours: Double, grams: Double) -> Bool {
        (hoursThreshold > 0 && hours - hoursAtReset >= hoursThreshold) ||
        (gramsThreshold > 0 && grams - gramsAtReset >= gramsThreshold)
    }
}

public struct PrinterSnapshot: Sendable {
    public var status = PrinterStatus()
    public var connected = false
    public var error: String?
    public var received: Date?
    public init() {}
    public init(status: PrinterStatus, connected: Bool, received: Date?) {
        self.status = status; self.connected = connected; self.received = received
    }
    public var fresh: Bool { received.map { Date().timeIntervalSince($0) < 60 } ?? false }
}

public struct CostSettings: Codable, Equatable, Sendable {
    public var filamentPerKg = 20.0
    public var electricityPerKWh = 0.0
    public var watts = 0.0
    public init() {}
    public func estimate(grams: Double, seconds: Int) -> Double {
        max(0, grams) * max(0, filamentPerKg) / 1000 + max(0, Double(seconds)) / 3600 * max(0, watts) / 1000 * max(0, electricityPerKWh)
    }
}

public enum Runout {
    public static func alternatives(_ current: Int, status: PrinterStatus) -> [AMSTray] {
        let trays = status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty && $0.id != current && $0.remain != 0 }
        guard let active = status.ams.flatMap(\.trays).first(where: { $0.id == current }) else { return [] }
        return trays.filter { $0.type.uppercased() == active.type.uppercased() }.sorted {
            if ($0.colorHex == active.colorHex) != ($1.colorHex == active.colorHex) { return $0.colorHex == active.colorHex }
            return $0.remain > $1.remain
        }
    }
}

        public enum MappingSafety {
            public static func issues(_ usage: [FilamentUse], mapping: [Int], status: PrinterStatus) -> [String] {
                let trays = status.ams.flatMap(\.trays)
                var issues: [String] = []
                for (i, use) in usage.enumerated() {
                    guard mapping.indices.contains(i) else { issues.append("Filament \(i + 1): choose a slot."); continue }
                    let slot = mapping[i]
                    if slot == PrinterCommand.externalSpool {
                        if let external = status.externalSpool, !external.type.isEmpty && !compatible(use.type, external.type) {
                            issues.append("Filament \(i + 1): external spool is \(external.type), but \(use.type) is required.")
                        } else if status.externalSpool == nil || status.externalSpool?.type.isEmpty == true {
                            issues.append("Filament \(i + 1): external spool not reported; verify it is loaded.")
                        }
                        continue
                    }
                    guard let tray = trays.first(where: { $0.id == slot }) else { issues.append("Filament \(i + 1): selected AMS slot is unavailable."); continue }
                    if tray.type.isEmpty { issues.append("Filament \(i + 1): selected AMS slot is empty."); continue }
                    if !compatible(use.type, tray.type) { issues.append("Filament \(i + 1): \(tray.type) is loaded, but \(use.type) is required."); continue }
                    if tray.remain == 0 { issues.append("Filament \(i + 1): selected AMS slot reports 0% remaining.") }
                    else if tray.remain > 0 && tray.remain <= 15 { issues.append("Filament \(i + 1): selected AMS slot is low (\(tray.remain)%).") }
                }
                return issues
            }

            public static func compatible(_ a: String, _ b: String) -> Bool {
                let x = a.uppercased(), y = b.uppercased()
                return x == y || x.split(separator: "-").first == y.split(separator: "-").first && !x.isEmpty
            }

            public static func blocking(_ issues: [String]) -> Bool {
                issues.contains { $0.contains("choose a slot") || $0.contains("unavailable") || $0.contains("empty") || $0.contains("required") || $0.contains("reports 0%") }
            }
}
