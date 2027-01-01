import Foundation

public struct CustomFilament: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var data: [String: ProfileValue]
    public var parent: String
    public var filename: String
    public var compatible: [String]
    public init(name: String, data: [String: ProfileValue], parent: String, filename: String, compatible: [String]) {
        self.name = name; self.data = data; self.parent = parent; self.filename = filename; self.compatible = compatible
    }
    public func matches(_ machine: String) -> Bool { compatible.isEmpty || compatible.contains { machine.contains($0) || $0.contains(machine) } }
    public static func parse(_ data: Data, filename: String) throws -> Self {
        var values = try JSONDecoder().decode([String: ProfileValue].self, from: data)
        if case let .object(inner) = values["data"] {
            let outerName = values["name"]
            values = inner
            if values["name"] == nil, let outerName { values["name"] = outerName }
        }
        let name = values["name"]?.string ?? filename.replacingOccurrences(of: ".json", with: "")
        let parent = values["inherits"]?.string ?? ""
        let compatible = values["compatible_printers"]?.array?.compactMap(\.string) ?? values["compatible_printers"]?.string.map { [$0] } ?? []
        guard !name.isEmpty, values["filament_type"] != nil || values["nozzle_temperature"] != nil || !parent.isEmpty else {
            throw NSError(domain: "LANtern", code: 422, userInfo: [NSLocalizedDescriptionKey: "This does not look like an Orca filament profile."])
        }
        return .init(name: name, data: values, parent: parent, filename: filename, compatible: compatible)
    }
}

public enum ProfileValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), array([ProfileValue]), object([String: ProfileValue]), null
    public var string: String? { if case let .string(v) = self { return v }; return nil }
    public var array: [ProfileValue]? { if case let .array(v) = self { return v }; return nil }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([ProfileValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: ProfileValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .string(v): try c.encode(v)
        case let .number(v): try c.encode(v)
        case let .bool(v): try c.encode(v)
        case let .array(v): try c.encode(v)
        case let .object(v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}

public struct CalibrationEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var printer: UUID
    public var date = Date()
    public var name: String
    public var result: String
    public var notes = ""
    public init(printer: UUID, name: String, result: String) { self.printer = printer; self.name = name; self.result = result }
}

public struct HMSRecord: Codable, Identifiable, Sendable {
    public var id: String { "\(printer.uuidString):\(attr):\(code)" }
    public var printer: UUID
    public var attr: Int
    public var code: Int
    public var first = Date()
    public var last = Date()
    public var cleared: Date?
    public var occurrences = 1
    public var notes = ""
    public init(printer: UUID, attr: Int, code: Int) { self.printer = printer; self.attr = attr; self.code = code }
}

public struct SearchCache: Codable, Sendable {
    public var key: String
    public var date = Date()
    public var models: [ModelSummary]
    public init(key: String, models: [ModelSummary]) { self.key = key; self.models = models }
    public static func key(_ query: String, _ sort: String, _ nsfw: Bool) -> String { "\(query.lowercased())|\(sort)|\(nsfw)" }
}
