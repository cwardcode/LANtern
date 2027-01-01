import LANternKit
import SwiftUI

struct CalibrationHistoryView: View {
    @EnvironmentObject var store: AppStore
    @State private var name = ""
    @State private var result = ""
    @State private var notes = ""
    var body: some View {
        Form {
            Section("Manual entry") {
                TextField("Calibration or filament test", text: $name)
                TextField("Result (e.g. K 0.020)", text: $result)
                TextField("Notes", text: $notes, axis: .vertical)
                Button("Record") { store.recordCalibration(name, result: result, notes: notes); name = ""; result = ""; notes = "" }.disabled(name.isEmpty)
            }
            Section("History for this printer") {
                ForEach(store.calibrations.filter { $0.printer == store.selectedPrinter }) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.name).font(.headline)
                        Text("\(entry.result) · \(entry.date.formatted())").font(.caption)
                        if !entry.notes.isEmpty { Text(entry.notes).font(.caption) }
                    }
                }
            }
        }.navigationTitle("Calibration history")
    }
}
