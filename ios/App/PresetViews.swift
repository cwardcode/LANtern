import LANternKit
import SwiftUI

struct PresetSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var preset: PrintPreset
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Preset name", text: $name)
                Text("Saves material, filament profile, slicing options, bed type and print options.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Save preset")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var value = preset; value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        value.id = UUID(); store.savePreset(value); dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { name = preset.name }
        }
        .presentationDetents([.medium])
    }
}

struct UsageSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let record: PrintRecord
    @State private var values: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Text("Progress-based usage is an estimate. Enter what was actually consumed; setting zero restores the previous deduction.")
                    .font(.footnote)
                ForEach(record.filaments.indices, id: \.self) { i in
                    HStack {
                        Text("Filament \(i + 1) · \(record.filaments[i].type)")
                        TextField("Grams", text: Binding(get: { values.indices.contains(i) ? values[i] : "" },
                                                        set: { if values.indices.contains(i) { values[i] = $0 } }))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text("g")
                    }
                }
                Button("No filament was used") { values = record.filaments.map { _ in "0" } }
            }
            .navigationTitle("Actual filament usage")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        store.setUsage(record, grams: values.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) })
                        dismiss()
                    }.disabled(values.count != record.filaments.count || values.contains { Double($0.replacingOccurrences(of: ",", with: ".")) == nil })
                }
            }
            .onAppear { values = record.usage.map { String(format: "%.1f", $0) } }
        }
        .presentationDetents([.medium])
    }
}
