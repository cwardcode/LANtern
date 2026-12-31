import ActivityKit
import Foundation

struct PrintActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var percent: Int
        var remainingMinutes: Int
        var state: String
        var layer: Int
        var totalLayers: Int
    }

    var jobName: String
    var printerSerial: String?
    var printerName: String?
}

/// Snapshot the app writes to the shared App Group so the home-screen widget can render it.
struct WidgetSnapshot: Codable {
    var state: String
    var jobName: String
    var percent: Int
    var remainingMinutes: Int
    var nozzle: Double
    var bed: Double
    var updated: Date

    static let groupKey = "snapshot"

    static func groupID() -> String {
        // Matches the App Group you add in Xcode: group.<bundle id of the app>.
        "group." + (Bundle.main.bundleIdentifier?.replacingOccurrences(of: ".widgets", with: "") ?? "com.cwardcode.lantern")
    }
}
