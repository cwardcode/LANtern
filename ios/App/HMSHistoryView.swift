import LANternKit
import SwiftUI

struct HMSHistoryView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            ForEach(store.hmsHistory.filter { $0.printer == store.selectedPrinter }) { entry in
                VStack(alignment: .leading) {
                    Text(String(format: "HMS %08X_%08X", entry.attr, entry.code)).font(.headline)
                    Text(entry.cleared == nil ? "Active" : "Cleared \(entry.cleared!.formatted())").font(.caption)
                    Text("First: \(entry.first.formatted()) · occurrences: \(entry.occurrences)").font(.caption)
                    if !entry.notes.isEmpty { Text(entry.notes).font(.caption) }
                }
            }
        }.navigationTitle("HMS history")
    }
}
