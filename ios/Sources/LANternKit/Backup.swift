import Foundation

public struct LANternBackup: Codable, Sendable {
    public struct ModelFile: Codable, Sendable {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }
    public var version = 1
    public var date = Date()
    public var printers: [PrinterProfile]
    public var selectedPrinter: UUID?
    public var presets: [PrintPreset]
    public var queue: [QueueItem]
    public var models: [LocalModel]
    public var files: [ModelFile]
    public var maintenance: [Maintenance]
    public var costs: CostSettings
    public var inventory: Inventory
    public var library = Library()
    public var photos: [ModelFile] = []
    public init(printers: [PrinterProfile], selectedPrinter: UUID?, presets: [PrintPreset], queue: [QueueItem],
                models: [LocalModel], files: [ModelFile], maintenance: [Maintenance], costs: CostSettings, inventory: Inventory) {
        self.printers = printers; self.selectedPrinter = selectedPrinter; self.presets = presets; self.queue = queue
        self.models = models; self.files = files; self.maintenance = maintenance; self.costs = costs; self.inventory = inventory
    }

    public static func sanitizedURL(_ value: String) -> String {
        guard var c = URLComponents(string: value) else { return "" }
        c.user = nil; c.password = nil; c.query = nil; c.fragment = nil
        return c.string ?? ""
    }

    public func validate() throws {
        guard version == 1, !printers.isEmpty, Set(printers.map(\.id)).count == printers.count else { throw BackupError.invalid }
        let names = Set(files.map(\.name))
        guard names.count == files.count, Set(models.map(\.id)).count == models.count else { throw BackupError.invalid }
        guard Set(photos.map(\.name)).count == photos.count, photos.allSatisfy({ !$0.name.isEmpty && !$0.name.contains("/") && !$0.name.contains("\\") && $0.name != "." && $0.name != ".." }) else { throw BackupError.invalid }
        for file in files {
            guard !file.name.isEmpty, !file.name.contains("/"), !file.name.contains("\\"), file.name != "." , file.name != "..",
                  file.data.count <= 200 * 1024 * 1024 else { throw BackupError.invalid }
        }

        guard models.allSatisfy({ names.contains($0.file) }) else { throw BackupError.invalid }
        let ids = Set(printers.map(\.id)), modelIDs = Set(models.map { $0.id.uuidString })
        guard queue.allSatisfy({ ids.contains($0.printerID) && modelIDs.contains($0.file) }),
              maintenance.allSatisfy({ ids.contains($0.printerID) }) else { throw BackupError.invalid }
    }

    enum CodingKeys: String, CodingKey { case version, date, printers, selectedPrinter, presets, queue, models, files, maintenance, costs, inventory, library, photos }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version); date = try c.decode(Date.self, forKey: .date)
        printers = try c.decode([PrinterProfile].self, forKey: .printers); selectedPrinter = try c.decodeIfPresent(UUID.self, forKey: .selectedPrinter)
        presets = try c.decode([PrintPreset].self, forKey: .presets); queue = try c.decode([QueueItem].self, forKey: .queue)
        models = try c.decode([LocalModel].self, forKey: .models); files = try c.decode([ModelFile].self, forKey: .files)
        maintenance = try c.decode([Maintenance].self, forKey: .maintenance); costs = try c.decode(CostSettings.self, forKey: .costs)
        inventory = try c.decode(Inventory.self, forKey: .inventory); library = try c.decodeIfPresent(Library.self, forKey: .library) ?? Library()
        photos = try c.decodeIfPresent([ModelFile].self, forKey: .photos) ?? []
    }

    public enum BackupError: LocalizedError { case invalid
        public var errorDescription: String? { "Invalid LANtern backup or missing model files." }
    }
}
