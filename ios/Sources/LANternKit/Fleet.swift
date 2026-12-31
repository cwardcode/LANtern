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
    public init(printerID: UUID, name: String, intervalDays: Int) {
        self.printerID = printerID; self.name = name; self.intervalDays = intervalDays
    }
    public func due(_ now: Date = Date()) -> Bool { last.map { now.timeIntervalSince($0) >= Double(intervalDays) * 86400 } ?? true }
}

public struct PrinterSnapshot: Sendable {
    public var status = PrinterStatus()
    public var connected = false
    public var error: String?
    public init() {}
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
