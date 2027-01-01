import LANternKit
import SwiftUI

struct FailureInvestigationView: View {
    @EnvironmentObject var store: AppStore
    let record: PrintRecord
    @State private var notes = false
    @State private var reuse: PrintRecord?
    @State private var recipe = false
    var events: [PrinterEvent] {
        store.timeline.filter { ($0.printer == record.printerID || record.printerID == nil && $0.printer == store.selectedPrinter) &&
            $0.date >= (record.started ?? record.date).addingTimeInterval(-120) && $0.date <= (record.ended ?? Date()).addingTimeInterval(120) }
            .sorted { $0.date < $1.date }
    }
    var body: some View {
        List {
            Section("Printer-reported") {
                LabeledContent("Outcome", value: record.stateLabel)
                if let reason = record.reason { Text(reason) }
                LabeledContent("Progress", value: "\(record.progress)%")
                if events.isEmpty { Text("No printer events were recorded in this window.").foregroundStyle(.secondary) }
                ForEach(events) { event in
                    VStack(alignment: .leading) { Text(event.title); if !event.detail.isEmpty { Text(event.detail).font(.caption) }; Text(event.date.formatted()).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("Your observations") {
                Button("Add or edit notes") { notes = true }
                if record.notes.isEmpty { Text("No notes recorded.").foregroundStyle(.secondary) } else { Text(record.notes) }
                ForEach(record.captures) { capture in
                    if let url = store.journalPhoto(capture.photo), let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        VStack(alignment: .leading) { Text(capture.stage).font(.caption); Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 150) }
                    }
                }
            }
            Section("Not known") { Text("LANtern does not diagnose hardware causes. Check the printer screen and your observations before retrying.").font(.footnote) }
            Section("Known-good recipe") {
                if let recipe = store.bundle(for: record)?.recipe, !recipe.isEmpty { Text(recipe) }
                Button("Edit recipe") { recipe = true }
                if let baseline = store.baseline(for: record) {
                    Text("Baseline: \(baseline.title) · \(baseline.date.formatted())")
                    if let preset = baseline.preset { Text("Filament: \(preset.filament) · layer \(preset.layerHeight) · plate \(preset.bedType)").font(.caption) }
                    Button("Use baseline settings") { reuse = baseline }
                } else { Text("No known-good baseline for this model.").foregroundStyle(.secondary) }
            }
        }.navigationTitle("Why did it fail?")
            .sheet(isPresented: $notes) { PrintNotesView(record: record) }
            .sheet(isPresented: $recipe) { RecipeEditorView(record: record) }
            .sheet(item: $reuse) { ReprintSheet(record: $0) }
    }
}

struct RecipeEditorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let record: PrintRecord
    @State private var recipe = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Setup, checks and known-good instructions", text: $recipe, axis: .vertical)
                Button("Save recipe") { store.saveRecipe(record, recipe: recipe); dismiss() }
            }
            .navigationTitle("Known-good recipe")
            .onAppear { recipe = store.bundle(for: record)?.recipe ?? "" }
        }
    }
}
