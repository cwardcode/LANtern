import LANternKit
import SwiftUI
import UniformTypeIdentifiers

struct QueueView: View {
    @EnvironmentObject var store: AppStore
    @State private var target: QueueItem?
    @State private var adding = false
    @State private var opening: LocalModel?
    @State private var openingItem: QueueItem?
    @State private var bed = false
    @State private var plate = false
    @State private var filament = false
    @State private var printer = false
    @State private var batch = false

    var body: some View {
        List {
            if store.activeQueue.isEmpty { Text("No queued jobs for this printer.").foregroundStyle(.secondary) }
            ForEach(store.activeQueue) { item in
                Button { bed = false; plate = false; filament = false; printer = false; target = item } label: {
                    VStack(alignment: .leading) {
                        Text(item.title).font(.headline)
                        Text("Plate \(item.plate) · \(store.models.contains { $0.id.uuidString == item.file } ? "Ready to review" : "Missing local file") · \(item.note.isEmpty ? "Manual start" : item.note)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Review queued job \(item.title)")
                .swipeActions {
                    Button("Remove", role: .destructive) { store.removeQueue(item.id) }
                }
            }
            .onMove { store.moveQueue($0, $1) }
            Section {
                Button("Add from local library") { adding = true }
                Button("Batch slice") { batch = true }.disabled(store.activeQueue.isEmpty)
                Text("Nothing starts automatically. Clear the bed and confirm the printer before starting each job.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Queue · \(store.activePrinter?.display ?? "Printer")")
        .toolbar { EditButton() }
        .sheet(isPresented: $adding) { QueueAddView() }
        .sheet(isPresented: $batch) { NavigationStack { BatchSliceView() } }
        .sheet(item: $target) { item in
            NavigationStack {
                Form {
                    Text(item.title).font(.headline)
                    Text("Printer: \(store.activePrinter?.display ?? "Not selected")")
                    Text("Plate: \(item.plate)")
                    if !item.note.isEmpty { Text(item.note) }
                    Toggle("Bed cleared", isOn: $bed)
                    Toggle("Correct plate installed", isOn: $plate)
                    Toggle("Filament checked", isOn: $filament)
                    Toggle("I confirm this printer", isOn: $printer)
                    Button("Confirm and review file") {
                        if let model = store.models.first(where: { $0.id.uuidString == item.file }) {
                            openingItem = item; target = nil; opening = model
                        }
                    }.disabled(!bed || !plate || !filament || !printer || store.selectedPrinter != item.printerID || !store.models.contains { $0.id.uuidString == item.file } ||
                               store.status.isPrinting || store.status.isPaused)
                }
                .navigationTitle("Queued job")
            }
        }
        .sheet(item: $opening) { model in
            NavigationStack { ImportView(file: store.modelURL(model), queued: openingItem) }
        }
    }
}

struct QueueAddView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var model: UUID?
    @State private var plate = 1
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                Picker("Model", selection: $model) {
                    Text("Choose").tag(Optional<UUID>.none)
                    ForEach(store.models) { Text($0.name).tag(Optional($0.id)) }
                }
                Stepper("Plate \(plate)", value: $plate, in: 1...36)
                TextField("Notes", text: $note)
                if store.models.isEmpty { Text("Add files in Files → Library first.").foregroundStyle(.secondary) }
            }
            .navigationTitle("Queue a model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        if let m = store.models.first(where: { $0.id == model }), let printer = store.selectedPrinter {
                            store.addQueue(QueueItem(printerID: printer, title: m.name, file: m.id.uuidString, plate: plate, note: note))
                            dismiss()
                        }
                    }.disabled(model == nil || store.selectedPrinter == nil)
                }
            }
        }
    }
}

struct LocalLibraryView: View {
    @EnvironmentObject var store: AppStore
    @State private var picking = false
    @State private var selected: URL?
    @State private var error: String?
    @State private var name = ""
    @State private var search = ""
    @State private var editing: LocalModel?
    @State private var opening: URL?
    @State private var revisions: LocalModel?
    @State private var bundle: LocalModel?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            ForEach(store.models.filter { search.isEmpty || ($0.name + " " + $0.tags.joined(separator: " ")).localizedCaseInsensitiveContains(search) }) { model in
                Button { opening = store.modelURL(model) } label: {
                    VStack(alignment: .leading) {
                        Text(model.name).font(.headline)
                        if !model.tags.isEmpty { Text(model.tags.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        if !model.notes.isEmpty { Text(model.notes).font(.caption).lineLimit(2) }
                    }
                }
                .swipeActions {
                    Button("Edit") { editing = model }
                    Button("Revisions") { revisions = model }
                    Button("Project bundle") { bundle = model }
                    Button("Print workflow") { bundle = model }
                    Button("Delete", role: .destructive) { store.removeModel(model) }
                }
            }
            Button("Add model file") { picking = true }
        }
        .searchable(text: $search)
        .navigationTitle("Local library")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { selected = url; name = url.deletingPathExtension().lastPathComponent }
        }
        .sheet(item: $selected) { url in
            NavigationStack {
                Form {
                    TextField("Name", text: $name)
                    Button("Save") {
                        do { try store.addModel(url, name: name); selected = nil }
                        catch { self.error = error.localizedDescription; selected = nil }
                    }.disabled(name.isEmpty)
                }.navigationTitle("Save model")
            }
        }
        .sheet(item: $editing) { model in ModelEditor(model: model) }
        .sheet(item: $opening) { url in NavigationStack { ImportView(file: url) } }
        .sheet(item: $revisions) { model in NavigationStack { RevisionsView(model: model) } }
        .sheet(item: $bundle) { model in NavigationStack { ModelBundleView(model: model) } }
    }
}

struct ModelEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let model: LocalModel
    @State private var name = ""
    @State private var tags = ""
    @State private var notes = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Tags (comma-separated)", text: $tags)
                TextField("Notes", text: $notes, axis: .vertical)
            }
            .navigationTitle("Model details")
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if let i = store.models.firstIndex(where: { $0.id == model.id }) {
                        store.models[i].name = name; store.models[i].notes = notes
                        store.models[i].tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        store.saveModels(); dismiss()
                    }
                }
            } }
            .onAppear { name = model.name; tags = model.tags.joined(separator: ", "); notes = model.notes }
        }
    }
}

struct MaintenanceView: View {
    @EnvironmentObject var store: AppStore
    @State private var name = ""
    @State private var days = 30
    @State private var hours = 0.0
    @State private var grams = 0.0
    var items: [Maintenance] { store.maintenance.filter { $0.printerID == store.selectedPrinter } }
    var usage: Analytics { .summarize(store.history) }
    var body: some View {
        List {
            ForEach(items) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.name)
                        Text(item.last.map { "Last: \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Never recorded")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.due() || item.usageDue(hours: usage.hours, grams: usage.grams) { Text("Due").foregroundStyle(.orange) }
                    Button("Done") {
                        if let i = store.maintenance.firstIndex(where: { $0.id == item.id }) {
                            store.maintenance[i].last = Date(); store.saveMaintenance()
                            store.maintenance[i].hoursAtReset = usage.hours; store.maintenance[i].gramsAtReset = usage.grams; store.saveMaintenance()
                        }
                    }.buttonStyle(.bordered)
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { items[$0].id }; store.maintenance.removeAll { ids.contains($0.id) }; store.saveMaintenance()
            }
            Section("Add reminder") {
                TextField("e.g. Clean build plate", text: $name)
                Stepper("Every \(days) days", value: $days, in: 1...365)
                Stepper("Or every \(Int(hours)) hours (0 off)", value: $hours, in: 0...1000, step: 10)
                Stepper("Or every \(Int(grams)) g (0 off)", value: $grams, in: 0...10000, step: 100)
                Button("Add") {
                    if let id = store.selectedPrinter, !name.isEmpty {
                        var item = Maintenance(printerID: id, name: name, intervalDays: days)
                        item.hoursThreshold = hours; item.gramsThreshold = grams
                        item.hoursAtReset = usage.hours; item.gramsAtReset = usage.grams
                        store.maintenance.append(item)
                        store.saveMaintenance(); name = ""
                    }
                }.disabled(name.isEmpty)
            }
        }.navigationTitle("Maintenance")
    }
}
