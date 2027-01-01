import Foundation

public struct MeshIssue: Codable, Identifiable, Sendable {
    public var id: String { "\(object):\(code)" }
    public let object: Int
    public let code: String
    public let message: String
    public let count: Int
}

public struct MeshReport: Codable, Sendable {
    public let issues: [MeshIssue]
    public let triangles: Int
    public let repairable: Bool
}

public struct ModelRevision: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var model: UUID
    public var name: String
    public var file: String
    public var date = Date()
    public init(model: UUID, name: String, file: String) { self.model = model; self.name = name; self.file = file }
}

public struct Analytics: Sendable {
    public let finished: Int
    public let failed: Int
    public let stopped: Int
    public let unconfirmed: Int
    public let grams: Double
    public let hours: Double
    public let estimatedHours: Double
    public var rate: Double? { finished + failed + stopped > 0 ? Double(finished) / Double(finished + failed + stopped) : nil }
    public static func summarize(_ records: [PrintRecord]) -> Self {
        let completed = records.filter { $0.started != nil }
        return .init(finished: completed.filter { $0.state == .finished }.count,
                     failed: completed.filter { $0.state == .failed }.count,
                     stopped: completed.filter { $0.state == .stopped }.count,
                     unconfirmed: completed.filter { $0.state == .unconfirmed }.count,
                     grams: completed.reduce(0) { $0 + $1.usage.reduce(0, +) },
                     hours: completed.reduce(0) { sum, r in
                         guard let start = r.started, let end = r.ended else { return sum }
                         return sum + max(0, end.timeIntervalSince(start)) / 3600
                     }, estimatedHours: Double(completed.compactMap(\.estimatedSeconds).reduce(0, +)) / 3600)
    }

}

public struct CostReport: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let grams: Double
        public let cost: Double
        public let hours: Double
        public static func group(_ records: [PrintRecord], byMaterial: Bool, inventory: Inventory, fallback: Double, electricity: CostSettings) -> [Self] {
            let grouped = Dictionary(grouping: records.filter { $0.started != nil }) { record in
                byMaterial ? (record.filaments.first?.type ?? "Unknown") : record.title
            }
            return grouped.map { key, items in
                let grams = items.reduce(0) { $0 + $1.usage.reduce(0, +) }
                let hours = items.reduce(0) { total, r in
                    guard let start = r.started, let end = r.ended else { return total }
                    return total + max(0, end.timeIntervalSince(start)) / 3600
                }
                let cost = items.reduce(0) { total, r in
                    if let saved = r.cost { return total + saved }
                    return total + inventory.cost(grams: r.usage, spoolIDs: r.spoolIDs, fallback: fallback) +
                        (r.started.flatMap { start in r.ended.map { electricity.estimate(grams: 0, seconds: Int($0.timeIntervalSince(start))) } } ?? 0)
                }
                return .init(name: key, grams: grams, cost: cost, hours: hours)
            }.sorted { $0.cost > $1.cost }
        }
}

public struct AlertSettings: Codable, Equatable, Sendable {
    public var finished = true
    public var failed = true
    public var runout = true
    public var quiet = false
    public var escalationMinutes = 0
    public init() {}
    public init(finished: Bool, failed: Bool, runout: Bool, quiet: Bool, escalationMinutes: Int) {
        self.finished = finished; self.failed = failed; self.runout = runout; self.quiet = quiet; self.escalationMinutes = escalationMinutes
    }
}

public struct SensorSettings: Codable, Equatable, Sendable {
    public var url = ""
    public var token = ""
    public var temperature = "temperature"
    public var humidity = "humidity"
    public init() {}
    public init(url: String, token: String, temperature: String, humidity: String) {
        self.url = url; self.token = token; self.temperature = temperature; self.humidity = humidity
    }
}

public struct SensorReading: Codable, Sendable {
    public let temperature: Double?
    public let humidity: Double?
    public init(temperature: Double?, humidity: Double?) { self.temperature = temperature; self.humidity = humidity }
}
