import Foundation

public struct PrinterEvent: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var printer: UUID
    public var date = Date()
    public var title: String
    public var detail = ""
    public init(printer: UUID, title: String, detail: String = "") { self.printer = printer; self.title = title; self.detail = detail }
}

public struct AMSReading: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var printer: UUID
    public var unit: Int
    public var date = Date()
    public var humidity: Int?
    public var temperature: Double?
    public init(printer: UUID, unit: Int, humidity: Int?, temperature: Double?) {
        self.printer = printer; self.unit = unit; self.humidity = humidity; self.temperature = temperature
    }
}

public enum DashboardCard: String, Codable, CaseIterable, Identifiable, Sendable {
    case job, camera, temperatures, controls, activeSpool, alerts
    public var id: String { rawValue }
    public var title: String {
        switch self { case .job: "Current job"; case .camera: "Camera"; case .temperatures: "Temperatures"; case .controls: "Controls"; case .activeSpool: "Active spool"; case .alerts: "Alerts" }
    }
    public static let defaults: [Self] = [.job, .camera, .temperatures, .controls, .activeSpool, .alerts]
}

public struct ModelBundle: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var model: UUID
    public var notes = ""
    public var preset: UUID?
    public var links: [String] = []
    public var baseline: UUID?
    public var marketplace: String?
    public var title: String?
    public var recipe: String = ""
    public init(model: UUID) { self.model = model }
    enum CodingKeys: String, CodingKey { case id, model, notes, preset, links, baseline, marketplace, title, recipe }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(); model = try c.decode(UUID.self, forKey: .model)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""; preset = try c.decodeIfPresent(UUID.self, forKey: .preset)
        links = try c.decodeIfPresent([String].self, forKey: .links) ?? []; baseline = try c.decodeIfPresent(UUID.self, forKey: .baseline)
        marketplace = try c.decodeIfPresent(String.self, forKey: .marketplace); title = try c.decodeIfPresent(String.self, forKey: .title)
        recipe = try c.decodeIfPresent(String.self, forKey: .recipe) ?? ""
    }
}

public struct KnowledgeEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var title: String
    public var text: String
    public var tag = ""
    public var date = Date()
    public init(title: String, text: String, tag: String = "") { self.title = title; self.text = text; self.tag = tag }
}

public struct HelpPage: Codable, Identifiable, Sendable {
    public var id: String { url }
    public var title: String
    public var url: String
    public var text: String
    public var date = Date()
    public init(title: String, url: String, text: String) { self.title = title; self.url = url; self.text = text }
}
