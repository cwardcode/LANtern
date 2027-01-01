import LANternKit
import SwiftUI

struct AttemptCompareView: View {
    @EnvironmentObject var store: AppStore
    @State private var left: UUID?
    @State private var right: UUID?
    var body: some View {
        Form {
            Picker("First attempt", selection: $left) { ForEach(store.history) { Text("\($0.title) · \($0.date.formatted())").tag(Optional($0.id)) } }
            Picker("Second attempt", selection: $right) { ForEach(store.history) { Text("\($0.title) · \($0.date.formatted())").tag(Optional($0.id)) } }
            if let a = store.history.first(where: { $0.id == left }), let b = store.history.first(where: { $0.id == right }) {
                if let baseline = store.baseline(for: b) { Text("Known-good baseline: \(baseline.title) · \(baseline.date.formatted())").font(.caption) }
                if a.state == .finished && (a.modelID != nil && a.modelID == b.modelID || a.title == b.title) {
                    Button("Use this as known-good baseline") { store.setBaseline(a) }.buttonStyle(.bordered)
                }
                LabeledContent("Outcome", value: "\(a.stateLabel) / \(b.stateLabel)")
                LabeledContent("Filament", value: "\(a.preset?.filament ?? "Unknown") / \(b.preset?.filament ?? "Unknown")")
                LabeledContent("Layer height", value: "\(a.preset?.layerHeight ?? 0) / \(b.preset?.layerHeight ?? 0)")
                LabeledContent("Infill", value: "\(a.preset?.infill ?? 0) / \(b.preset?.infill ?? 0)")
                LabeledContent("Build plate", value: "\(a.preset?.bedType ?? "Unknown") / \(b.preset?.bedType ?? "Unknown")")
                LabeledContent("Estimated grams", value: "\(Int(a.usage.reduce(0,+))) / \(Int(b.usage.reduce(0,+)))")
                if let p = a.preset, let q = b.preset {
                    let changes = p.conflicts(with: q)
                    if changes.isEmpty { Text("No recorded preset differences.").foregroundStyle(.secondary) }
                    ForEach(changes, id: \.self) { Text($0).font(.caption) }
                }
                if let first = a.quality, let second = b.quality { LabeledContent("Quality", value: "\(first.rawValue) / \(second.rawValue)") }
                Text("For G-code differences, use Files → Compare with the corresponding sliced files.").font(.footnote)
            }
        }.navigationTitle("Compare attempts")
        .onChange(of: right) {
            if let record = store.history.first(where: { $0.id == right }), let baseline = store.baseline(for: record) { left = baseline.id }
        }
    }
}

struct AnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @State private var byMaterial = false
    var stats: Analytics { .summarize(store.history) }
    var body: some View {
        List {
            Section("Print outcomes") {
                LabeledContent("Finished", value: "\(stats.finished)")
                LabeledContent("Failed", value: "\(stats.failed)")
                LabeledContent("Stopped", value: "\(stats.stopped)")
                LabeledContent("Unconfirmed", value: "\(stats.unconfirmed)")
                if let rate = stats.rate { LabeledContent("Success rate", value: "\(Int(rate * 100))%") }
            }
            Section("Estimates") {
                LabeledContent("Filament used", value: String(format: "%.1f g", stats.grams))
                LabeledContent("Completed print time", value: String(format: "%.1f h", stats.hours))
                LabeledContent("Slicer estimate (when recorded)", value: String(format: "%.1f h", stats.estimatedHours))
                Text("Slicer-based usage is estimated. Unconfirmed outcomes are excluded from success rate.").font(.footnote)
            }
            Section("Cost report") {
                Toggle("Group by material", isOn: $byMaterial)
                ForEach(CostReport.group(store.history, byMaterial: byMaterial, inventory: store.inventory, fallback: store.costs.filamentPerKg, electricity: store.costs)) { row in
                    VStack(alignment: .leading) {
                        Text(row.name).font(.headline)
                        Text("\(row.grams, specifier: "%.1f") g · \(row.hours, specifier: "%.1f") h · \(row.cost, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))").font(.caption)
                    }
                }
                Text("Costs are estimates unless actual usage was entered; duration uses recorded completion time when available.").font(.caption)
            }
        }.navigationTitle("Print analytics")
    }
}

struct BatchSliceView: View {
    @EnvironmentObject var store: AppStore
    @State private var selected = Set<UUID>()
    @State private var preset: UUID?
    @State private var results: [String] = []
    @State private var busy = false
    var body: some View {
        List {
            Section("Models") {
                ForEach(store.activeQueue) { item in
                    Button { if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) } } label: {
                        Label(item.title, systemImage: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
            if !store.presets.isEmpty {
                Picker("Preset", selection: $preset) {
                    Text("Default").tag(Optional<UUID>.none)
                    ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            Button("Slice selected") { Task { await run() } }.disabled(selected.isEmpty || busy)
            if busy { ProgressView() }
            ForEach(results, id: \.self) { Text($0).font(.footnote) }
            Text("This only slices. It never uploads or starts a print.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Batch slicing")
    }
    func run() async {
        guard let proxy = store.proxy else { return }
        busy = true; defer { busy = false }; results = []
        let p = store.presets.first { $0.id == preset }
        for item in store.activeQueue where selected.contains(item.id) {
            guard let model = store.models.first(where: { $0.id.uuidString == item.file }) else { results.append("\(item.title): missing file"); continue }
            do {
                let data = try Data(contentsOf: store.modelURL(model))
                var job = try await proxy.importFile(name: model.file, data: data, filaments: [p?.filament ?? "Bambu PLA Basic @BBL X1C"],
                    options: .init(layerHeight: p?.layerHeight, infill: p.flatMap { $0.infill > 0 ? Int($0.infill) : nil }, supports: p?.supportsOn == true ? p?.supports : nil, bedType: p?.bedType, machine: store.activePrinter?.machine, advanced: p?.advanced),
                    title: item.title, plate: item.plate)
                while !["done","failed"].contains(job.state) { try await Task.sleep(for: .seconds(2)); job = try await proxy.job(job.id) }
                results.append("\(item.title): \(job.state == "done" ? "ready" : job.error ?? "failed")")
                if job.state == "done" { store.rememberSlice(job) }
            } catch { results.append("\(item.title): \(error.localizedDescription)") }
        }
    }
}

struct RevisionsView: View {
    @EnvironmentObject var store: AppStore
    let model: LocalModel
    @State private var error: String?
    var body: some View {
        List {
            ForEach(store.revisions.filter { $0.model == model.id }) { revision in
                VStack(alignment: .leading) {
                    Text(revision.name)
                    Text(revision.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    Button("Restore revision") {
                        do {
                            let dest = store.modelURL(model)
                            if FileManager.default.fileExists(atPath: dest.path) {
                                try store.saveRevision(model, data: Data(contentsOf: dest), name: "Before restore")
                            }
                            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                            try FileManager.default.copyItem(at: store.revisionURL(revision), to: dest)
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(.bordered)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }.navigationTitle("Model revisions")
    }
}
