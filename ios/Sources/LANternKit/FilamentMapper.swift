import Foundation

public enum FilamentMapper {
    /// Suggest an AMS slot for each filament the sliced file needs: same material first, then the
    /// closest color. Slots are not reused. Returns the external spool (254) when nothing fits.
    public static func suggest(needed: [FilamentUse], trays: [AMSTray]) -> [Int] {
        var free = trays.filter { !$0.type.isEmpty }
        return needed.map { use in
            let pool = free.filter { $0.type.caseInsensitiveCompare(use.type) == .orderedSame }
            guard let best = pool.min(by: { distance($0.colorHex, use.color) < distance($1.colorHex, use.color) }) else {
                return PrinterCommand.externalSpool
            }
            free.removeAll { $0.id == best.id }
            return best.id
        }
    }

    static func distance(_ a: String, _ b: String) -> Int {
        func rgb(_ h: String) -> (Int, Int, Int) {
            let v = Int(h.prefix(6), radix: 16) ?? 0
            return ((v >> 16) & 255, (v >> 8) & 255, v & 255)
        }
        let (r1, g1, b1) = rgb(a), (r2, g2, b2) = rgb(b)
        return (r1 - r2) * (r1 - r2) + (g1 - g2) * (g1 - g2) + (b1 - b2) * (b1 - b2)
    }
}
