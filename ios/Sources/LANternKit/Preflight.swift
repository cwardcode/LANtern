import Foundation

public struct PreflightCheck: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let detail: String
    public let blocking: Bool

    public static func summary(printer: String, file: String, plate: Int, material: String, nozzle: String, checks: [Self]) -> [String] {
        ["Printer: \(printer)", "File: \(file)", "Plate: \(plate)", "Filament: \(material)", "Nozzle: \(nozzle.isEmpty ? "Not reported" : nozzle)",
         "Blockers: \(checks.filter(\.blocking).count)", "Warnings: \(checks.filter { !$0.blocking }.count)"]
    }

    public static func combined(_ checks: [Self], mapping: [String]) -> [Self] {
        checks + mapping.map { .init(title: "Filament mapping", detail: $0, blocking: MappingSafety.blocking([$0])) }
    }

    public static func checks(status: PrinterStatus, connected: Bool, fresh: Bool, plate: Int, selectedPlate: String,
                              slicedPlate: String?, nozzle: String?, outside: Bool, usage: [FilamentUse],
                              mapping: [Int], inventory: Inventory) -> [Self] {
        var checks: [Self] = []
        if !connected || !fresh { checks.append(.init(title: "Printer status", detail: "Wait for fresh printer telemetry before starting.", blocking: true)) }
        if status.isPrinting || status.isPaused { checks.append(.init(title: "Printer busy", detail: "Wait for the current job to end or stop it on the printer.", blocking: true)) }
        if status.sdCard == false { checks.append(.init(title: "SD card", detail: "The printer reports no SD card.", blocking: true)) }
        if plate < 1 { checks.append(.init(title: "Plate", detail: "Select a valid project plate.", blocking: true)) }
        else { checks.append(.init(title: "Project plate", detail: "Plate \(plate)", blocking: false)) }
        if outside { checks.append(.init(title: "Printable area", detail: "Part of the model is outside the printable area.", blocking: true)) }
        if let nozzle, !nozzle.isEmpty, !status.nozzleDiameter.isEmpty,
           Double(nozzle) != nil, Double(status.nozzleDiameter) != nil, Double(nozzle) != Double(status.nozzleDiameter) {
            checks.append(.init(title: "Nozzle mismatch", detail: "File: \(nozzle) mm; printer: \(status.nozzleDiameter) mm.", blocking: true))
        }
        if let slicedPlate, !slicedPlate.isEmpty, !selectedPlate.isEmpty,
           slicedPlate.caseInsensitiveCompare(selectedPlate) != .orderedSame {
            checks.append(.init(title: "Build plate", detail: "File: \(slicedPlate); selected: \(selectedPlate). Check the physical plate.", blocking: false))
        } else if !selectedPlate.isEmpty {
            checks.append(.init(title: "Build plate", detail: "Check that \(selectedPlate) is installed.", blocking: false))
        }
        let slots = mapping.filter { $0 != PrinterCommand.externalSpool }
        if Set(slots).count != slots.count { checks.append(.init(title: "Duplicate AMS slots", detail: "Assign a separate slot to each filament.", blocking: true)) }
        for (i, use) in usage.enumerated() {
            guard mapping.indices.contains(i) else { continue }
            let slot = mapping[i]
            if let spool = inventory.spool(inSlot: slot) {
                let need = usage.enumerated().filter { $0.offset < mapping.count && mapping[$0.offset] == slot }.reduce(0) { $0 + $1.element.usedG }
                if spool.remainingGrams < need {
                    checks.append(.init(title: "Filament shortfall", detail: "\(spool.name): \(Int(ceil(need - spool.remainingGrams))) g short; \(Int(spool.remainingGrams)) g estimated remaining.", blocking: false))
                }
            } else if slot == PrinterCommand.externalSpool {
                checks.append(.init(title: "External spool", detail: "Confirm the physical \(use.type) spool; remaining grams are unknown.", blocking: false))
            }
        }
        return checks
    }
}
