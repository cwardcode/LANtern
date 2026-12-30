import Foundation

public struct PrintRecord: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var date: Date
    public var title: String
    public var source: String          // provider name, "import" or "sd card"
    public var sdPath: String          // where the sliced file lives on the printer
    public var md5: String
    public var thumbnail: String?
    public var filaments: [FilamentUse]
    public var plate: Int?             // nil means plate 1

    public init(date: Date = Date(), title: String, source: String, sdPath: String, md5: String,
                thumbnail: String? = nil, filaments: [FilamentUse] = [], plate: Int? = nil) {
        self.date = date; self.title = title; self.source = source; self.sdPath = sdPath
        self.md5 = md5; self.thumbnail = thumbnail; self.filaments = filaments; self.plate = plate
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
        history.removeAll { $0.sdPath == r.sdPath && $0.md5 == r.md5 && ($0.plate ?? 1) == (r.plate ?? 1) }   // reprints bubble to the top
        history.insert(r, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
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

    public init(name: String, material: String, colorHex: String, totalGrams: Double = 1000,
                remainingGrams: Double? = nil, slot: Int? = nil) {
        self.name = name; self.material = material; self.colorHex = colorHex
        self.totalGrams = totalGrams; self.remainingGrams = remainingGrams ?? totalGrams; self.slot = slot
    }

    public var fraction: Double { totalGrams > 0 ? max(0, min(1, remainingGrams / totalGrams)) : 0 }
}

/// Spool inventory with weight tracking; usage is deducted when a print starts.
public struct Inventory: Codable, Equatable, Sendable {
    public var spools: [Spool] = []
    public var lowThresholdGrams = 100.0

    public init() {}

    public func spool(inSlot slot: Int) -> Spool? { spools.first { $0.slot == slot } }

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

    public var lowSpools: [Spool] { spools.filter { $0.remainingGrams <= lowThresholdGrams } }

    /// True when a spool can't cover the grams a print needs.
    public func shortfalls(usage: [FilamentUse], mapping: [Int]) -> [Spool] {
        zip(usage, mapping).compactMap { use, slot in
            guard let s = spool(inSlot: slot), s.remainingGrams < use.usedG else { return nil }
            return s
        }
    }
}

public struct JSONFile<T: Codable> {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    public func load(default value: T) -> T {
        guard let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(T.self, from: d) else { return value }
        return v
    }

    public func save(_ value: T) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(value) { try? d.write(to: url, options: .atomic) }
    }
}
