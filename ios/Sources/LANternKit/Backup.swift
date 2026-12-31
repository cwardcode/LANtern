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
        for file in files {
            guard !file.name.isEmpty, !file.name.contains("/"), !file.name.contains("\\"), file.name != "." , file.name != "..",
                  file.data.count <= 200 * 1024 * 1024 else { throw BackupError.invalid }
        }
        guard models.allSatisfy({ names.contains($0.file) }) else { throw BackupError.invalid }
        let ids = Set(printers.map(\.id)), modelIDs = Set(models.map { $0.id.uuidString })
        guard queue.allSatisfy({ ids.contains($0.printerID) && modelIDs.contains($0.file) }),
              maintenance.allSatisfy({ ids.contains($0.printerID) }) else { throw BackupError.invalid }
    }

    public enum BackupError: LocalizedError { case invalid
        public var errorDescription: String? { "Invalid LANtern backup or missing model files." }
    }
}
