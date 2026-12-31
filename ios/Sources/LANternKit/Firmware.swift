import Foundation

public enum Firmware {
    public static let mqttLast = "01.08.05.00"
    public static let offlineMinimum = "01.08.02.00"

    public static func parts(_ value: String) -> [Int]? {
        let p = value.split(separator: ".")
        guard p.count == 4, p.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }) else { return nil }
        return p.compactMap { Int($0) }
    }

    public static func compare(_ a: String, _ b: String) -> Int? {
        guard let x = parts(a), let y = parts(b) else { return nil }
        for (l, r) in zip(x, y) { if l != r { return l < r ? -1 : 1 } }
        return 0
    }

    public static func mqttAvailable(_ current: String) -> Bool { compare(current, mqttLast).map { $0 < 0 } ?? false }
    public static func offlineAvailable(_ current: String) -> Bool { compare(current, offlineMinimum).map { $0 >= 0 } ?? false }

    public static let mqttURL = "https://public-cdn.bblmw.com/upgrade/device/BL-P001/01.08.05.00/product/02c0a59ff7/ota-p001_v01.08.05.00-20250312100742.json.sig"
}
