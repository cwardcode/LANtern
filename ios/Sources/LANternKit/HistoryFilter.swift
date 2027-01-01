import Foundation

public struct HistoryFilter: Codable, Equatable, Sendable {
    public var query = ""
    public var outcome = ""
    public var material = ""
    public var spool: UUID?
    public var printer: UUID?
    public var days = 0
    public var savedName = ""
    public init() {}
    public func matches(_ record: PrintRecord, now: Date = Date()) -> Bool {
        if !query.isEmpty && !(record.title + " " + record.notes + " " + record.source).localizedCaseInsensitiveContains(query) { return false }
        if !outcome.isEmpty && record.state?.rawValue != outcome { return false }
        if !material.isEmpty && !record.filaments.contains(where: { $0.type.caseInsensitiveCompare(material) == .orderedSame }) { return false }
        if let spool, !record.spoolIDs.contains(spool) { return false }
        if let printer, record.printerID != printer { return false }
        if days > 0 && now.timeIntervalSince(record.date) > Double(days) * 86400 { return false }
        return true
    }
}
