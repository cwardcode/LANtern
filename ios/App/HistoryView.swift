import AVKit
import LANternKit
import SwiftUI
import UniformTypeIdentifiers

/// Print history with thumbnails and one-tap reprint.
struct HistoryView: View {
    @EnvironmentObject var store: AppStore
    @State private var reprinting: PrintRecord?
    @State private var usageRecord: PrintRecord?
    @State private var note: PrintRecord?
    @State private var recovery: PrintRecord?
    @State private var compare = false
    @State private var investigation: PrintRecord?
    @State private var filter = HistoryFilter()
    @State private var filters = false
    @State private var group = false
    @State private var recipe: PrintRecord?

    var filtered: [PrintRecord] {
        let source = filter.printer == nil ? store.history : store.library.history
        return source.filter { filter.matches($0) }
    }

    var body: some View {
        List {
            if group {
                Section("Model groups") {
                    ForEach(Array(Set(store.history.map(\.title))).sorted(), id: \.self) { title in
                        Button(title) { filter.query = title }
                    }
                }
            }
            ForEach(filtered) { r in
                Button { reprinting = r } label: {
                    HStack(spacing: 12) {
                        thumb(r).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(r.source.capitalized) · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            if r.state != nil {
                                Text("\(r.stateLabel)\(r.progress > 0 ? " · \(r.progress)%" : "")")
                                    .font(.caption).foregroundStyle(r.state == .failed || r.state == .rejected ? .red : .secondary)
                            }
                            if let reason = r.reason { Text(reason).font(.caption).foregroundStyle(.red).lineLimit(2) }
                            if let note = r.recoveryNote { Text(note).font(.caption).foregroundStyle(.orange).lineLimit(2) }
                            if !r.notes.isEmpty { Text(r.notes).font(.caption).lineLimit(2) }
                            if let quality = r.quality { Text(quality.rawValue).font(.caption).foregroundStyle(.secondary) }
                            if let cost = r.cost { Text("Estimated cost: \(cost, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Image(systemName: "arrow.clockwise").foregroundStyle(Color.accentGreen)
                    }
                }
                .buttonStyle(.plain)
                .comfortableTap()
                .accessibilityLabel("\(r.title), \(r.stateLabel)")
                .swipeActions {
                    if r.state == .failed || r.state == .stopped || r.state == .unconfirmed {
                        Button("Usage") { usageRecord = r }.tint(.orange)
                    }
                    if let preset = r.preset {
                        Button("Save preset") { store.savePreset(preset) }.tint(.accentGreen)
                    }
                    if r.state == .finished, r.preset != nil {
                        Button("Reuse settings") { reprinting = r }.tint(.accentGreen)
                    }
                    Button("Notes") { note = r }
                    Button("Recipe") { recipe = r }
                    if r.state == .failed || r.state == .stopped || r.state == .unconfirmed { Button("Why?") { investigation = r }.tint(.orange).accessibilityLabel("Investigate why this print failed") }
                    if r.state == .finished { Button("Set baseline") { store.setBaseline(r) } }
                    if r.recoveryNote != nil || r.state == .unconfirmed || r.state == .failed || r.state == .paused {
                        Button("Recovery") { recovery = r }.tint(.orange)
                    }
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { filtered[$0].id }
                store.library.history.removeAll { ids.contains($0.id) }
            }
        }
        .overlay {
            if filtered.isEmpty && store.history.isEmpty {
                ContentUnavailableView("No prints yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Prints you start from LANtern appear here for easy reprinting."))
            }
            if filtered.isEmpty && !store.history.isEmpty { ContentUnavailableView.search(text: filter.query) }
        }
        .sheet(item: $reprinting) { ReprintSheet(record: $0) }
        .sheet(item: $usageRecord) { UsageSheet(record: $0) }
        .sheet(item: $note) { record in PrintNotesView(record: record) }
        .sheet(item: $recipe) { record in RecipeEditorView(record: record) }
        .sheet(item: $recovery) { record in NavigationStack { RecoveryView(record: record) } }
        .searchable(text: $filter.query, prompt: "Search prints and notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Compare attempts") { compare = true }.disabled(store.history.count < 2) }
            ToolbarItem(placement: .topBarTrailing) { Button("Filters") { filters = true } }
            ToolbarItem(placement: .topBarTrailing) { Button("Groups") { group.toggle() } }
        }
        .sheet(isPresented: $filters) { NavigationStack { HistoryFilterView(filter: $filter) } }
        .sheet(isPresented: $compare) { NavigationStack { AttemptCompareView() } }
        .sheet(item: $investigation) { record in NavigationStack { FailureInvestigationView(record: record) } }
    }

    @ViewBuilder func thumb(_ r: PrintRecord) -> some View {
        let url = store.proxy?.thumbnailURL(printerIP: store.printerIP, accessCode: store.accessCode, path: r.sdPath)
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            AsyncImage(url: r.thumbnail.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                Color.gray.opacity(0.2)
            }
        }
    }
}

struct ReprintSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let record: PrintRecord
    @State private var usage: [FilamentUse] = []
    @State private var md5 = ""
    @State private var mapping: [Int] = []
    @State private var options = PrinterCommand.PrintOptions()
    @State private var error: String?
    @State private var loading = true
    @State private var info: ProxyClient.PrinterFileInfo?
    @State private var plate: Int?
    @State private var saving = false
    @State private var offline = false
    @State private var retryConfirmed = false

    var trays: [AMSTray] { store.status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if loading { ProgressView() }
                    if let error { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                    if record.state == .failed || record.state == .stopped || record.state == .unconfirmed {
                        Card(title: "Before retrying", icon: "arrow.clockwise") {
                            Text("Previous outcome: \(record.stateLabel)")
                            if let reason = record.reason { Text(reason).font(.caption) }
                            Text(info != nil ? "File found on printer; checksum \(md5.prefix(8))." : offline ? "File not verified; using cached details." : "Checking the printer file…").font(.caption)
                            if !record.md5.isEmpty && !md5.isEmpty && record.md5 != md5 { Text("Warning: file checksum changed since the earlier attempt.").foregroundStyle(.orange) }
                            Toggle("I checked the printer and want to retry", isOn: $retryConfirmed)
                        }
                    }
                    if offline { Label("Proxy unavailable. Using cached file details; LANtern cannot verify that the file still exists on the SD card.", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.orange) }
                    if let info {
                        if let plates = info.plates, plates.count > 1 {
                            Picker("Plate", selection: Binding(get: { plate ?? 1 }, set: { plate = $0; Task { await load() } })) {
                                ForEach(plates, id: \.self) { Text("Plate \($0)").tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                        PreviewCard(image: info.preview, prediction: info.prediction, weight: info.weight,
                                    warnings: info.warnings ?? [])
                    }
                    if !usage.isEmpty {
                        Card(title: "Assign filaments", icon: "square.stack.3d.up.fill") {
                            MappingEditor(usage: usage, mapping: $mapping, trays: trays)
                            PreflightView(usage: usage, mapping: mapping, printer: store.activePrinter?.display ?? "Printer",
                                          plate: plate ?? 1, selectedPlate: record.preset?.bedType ?? "", slicedPlate: info?.bedType,
                                          nozzle: info?.nozzleDiameter, outside: info?.outside == true, file: record.sdPath)
                            ForEach(store.scopedInventory.shortfalls(usage: usage, mapping: mapping)) { sp in
                                Label("\(sp.name) may run out", systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        Card(title: "Before printing", icon: "checklist") {
                            PrintOptionsEditor(options: $options)
                            Button {
                                var r = record
                                r.md5 = md5
                                r.filaments = usage
                                r.plate = plate
                                if store.launch(r, mapping: mapping, options: options) {
                                    dismiss()
                                } else {
                                    error = store.lastError ?? "Unable to send the print request"
                                }
                            } label: {
                                Label("Reprint", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent).tint(.accentGreen)
                            .disabled(!preflightOK || (record.state == .failed || record.state == .stopped || record.state == .unconfirmed) && !retryConfirmed)
                        }
                    }
                    if record.preset != nil {
                        Button("Save these settings as a preset") { saving = true }.buttonStyle(.bordered)
                    }
                }
                .padding()
            }
            .screenBackground()
            .navigationTitle(record.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $saving) {
                if let preset = record.preset { PresetSheet(preset: preset) }
            }
            .task {
                plate = record.plate
                options = record.preset?.options ?? PrinterCommand.PrintOptions()
                await load()
            }
        }
    }

    var preflightOK: Bool {
        !PreflightCheck.checks(status: store.status, connected: store.connected, fresh: store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true,
                               plate: plate ?? 1, selectedPlate: record.preset?.bedType ?? "", slicedPlate: info?.bedType, nozzle: info?.nozzleDiameter, outside: info?.outside == true,
                               usage: usage, mapping: mapping, inventory: store.scopedInventory).contains(where: \.blocking) &&
        !MappingSafety.blocking(MappingSafety.issues(usage, mapping: mapping, status: store.status))
    }

    func load() async {
        loading = true
        defer { loading = false }
        usage = []
        do {
            guard let proxy = store.proxy else { if !cached() { error = "No proxy is configured and no cached file details are available." }; return }
            let reply = try await proxy.printerFileInfo(printerIP: store.printerIP, accessCode: store.accessCode,
                                                               path: record.sdPath, plate: plate)
            info = reply
            plate = reply.plate
            let info = reply
            usage = info.filamentInfo
            md5 = info.md5
            mapping = record.mapping?.count == usage.count ? record.mapping ?? [] : FilamentMapper.suggest(needed: usage, trays: trays)
            if mapping.isEmpty { mapping = usage.map { _ in PrinterCommand.externalSpool } }
        } catch {
            if !cached() { self.error = "The file details are unavailable: \(error.localizedDescription)" }
        }
    }

    func cached() -> Bool {
        guard !record.md5.isEmpty, !record.filaments.isEmpty else { return false }
        offline = true; usage = record.filaments; md5 = record.md5; plate = record.plate ?? 1
        mapping = record.mapping?.count == usage.count ? record.mapping ?? [] : FilamentMapper.suggest(needed: usage, trays: trays)
        return true
    }
}

/// Plays a timelapse video from the printer's SD card via the proxy.
struct VideoSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VideoPlayer(player: AVPlayer(url: url)).ignoresSafeArea()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Pick a model file from Files (e.g. downloaded from MakerWorld), slice it, and print.
struct ImportView: View {
    @EnvironmentObject var store: AppStore
    /// Set when the file was downloaded from a search result.
    var model: ModelSummary?
    @State var file: URL?
    var downloaded = false
    var queued: QueueItem? = nil
    @State private var zipNames: [String] = []
    @State private var picking = false
    @State private var material = "PLA"
    @State private var layerHeight = 0.0
    @State private var infill = 0.0
    @State private var supportsOn = false
    @State private var supports = false
    @State private var options = PrinterCommand.PrintOptions()
    @State private var status: String?
    @State private var job: SliceJob?
    @State private var name = ""
    @State private var mapping: [Int] = []
    @State private var done = false
    @State private var inspection: ModelInspection?
    @State private var member = ""
    @State private var plate = 1
    @State private var arrange = false
    @State private var busy = false
    @State private var preview: Data?
    @State private var inspecting = false
    @State private var inspected: String?
    @State private var filament = "Bambu PLA Basic @BBL X1C"
    @State private var profiles: [String] = []
    @State private var selectedPreset: UUID?
    @State private var saving = false
    @State private var selectedSpool: UUID?
    @State private var painting = false
    @State private var painted: Data?
    @State private var paintCount = 1
    @State private var palette = ["FFFFFF", "FF0000", "0000FF", "FFFF00"]
    @State private var advanced: [String: String] = [:]
    @State private var transforming = false
    @State private var exportingProfile = false
    @State private var profileDocument: BackupFile?
    @State private var meshReport: MeshReport?
    @State private var meshBusy = false
    @State private var provenance = false
    @State private var importingProfile = false
    @AppStorage(SliceOptionsEditor.plateKey) private var bedType = SliceOptionsEditor.defaultPlate

    /// Anything that changes the sliced result.
    var sliceSettings: String {
        "\(material) \(filament) \(layerHeight) \(infill) \(supportsOn) \(supports) \(plate) \(arrange) \(bedType) \(paintCount) \(advanced)"
    }

    var trays: [AMSTray] { store.status.ams.flatMap(\.trays).filter { $0.supportsLegacyMapping && !$0.type.isEmpty } }

    var preset: PrintPreset {
        var p = PrintPreset(name: model?.title ?? name, material: material, filament: filament, layerHeight: layerHeight, infill: infill,
                            supportsOn: supportsOn, supports: supports, bedType: bedType, options: options)
        p.advanced = advanced
        p.printerModel = store.activePrinter?.machine ?? ""; p.nozzle = store.status.nozzleDiameter
        return p
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card(title: "Import a model", icon: "square.and.arrow.down") {
                    if !downloaded {
                        Text("Choose an .stl, .3mf, .step or .zip file, or download one with the browser on the Models tab.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Material", selection: $material) {
                        ForEach(Array(Set(PrintView.materials + store.scopedInventory.spools.map(\.material))).sorted(), id: \.self) { Text($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: material) { filament = PrintView.profile(for: material) }
                    if !store.presets.isEmpty {
                        Picker("Saved preset", selection: $selectedPreset) {
                            Text("None").tag(Optional<UUID>.none)
                            ForEach(store.presets) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .onChange(of: selectedPreset) { if let p = store.presets.first(where: { $0.id == selectedPreset }) { apply(p) } }
                    }
                    Picker("Filament profile", selection: $filament) {
                        ForEach(Array(Set([PrintView.profile(for: material), filament] + store.customFilaments.map(\.name) + profiles.filter {
                            $0.uppercased().contains(material.uppercased()) && ($0.contains("@BBL X1C") || $0.contains("@BBL \(profileSuffix)"))
                        })).sorted(), id: \.self) { Text($0.replacingOccurrences(of: " @BBL X1C", with: "")).tag($0) }
                    }
                    if let custom = store.customFilaments.first(where: { $0.name == filament }) {
                        Text("Custom profile: \(custom.filename)\(custom.parent.isEmpty ? "" : " · inherits \(custom.parent)")").font(.caption)
                        if !custom.matches(store.activePrinter?.machine ?? "") { Text("This profile does not list the selected printer as compatible.").font(.caption).foregroundStyle(.orange) }
                        Text("App build plate: \(bedType)").font(.caption).foregroundStyle(.secondary)
                    }
                    if let preset = store.presets.first(where: { $0.id == selectedPreset }) {
                        ForEach(preset.warnings(machine: store.activePrinter?.machine ?? "", nozzle: store.status.nozzleDiameter), id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        }
                        ForEach(preset.conflicts(with: self.preset), id: \.self) { conflict in
                            Text("Preset difference: \(conflict)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Import filament profile") { importingProfile = true }.buttonStyle(.bordered)
                    Button("Settings provenance") { provenance = true }.buttonStyle(.bordered)
                    if !advanced.isEmpty || layerHeight > 0 || infill > 0 || supportsOn {
                        Text("App overrides: \(advanced.keys.sorted().joined(separator: ", "))\(layerHeight > 0 ? " layer height" : "")\(infill > 0 ? " infill" : "")\(supportsOn ? " supports" : "")").font(.caption).foregroundStyle(.secondary)
                    }
                    if !store.scopedInventory.spools.isEmpty {
                        Picker("Library filament", selection: Binding(get: { selectedSpool },
                                                                     set: { id in
                            if let spool = store.scopedInventory.spools.first(where: { $0.id == id }) {
                                selectedSpool = id
                                material = spool.material
                                filament = spool.profile.isEmpty ? PrintView.profile(for: spool.material) : spool.profile
                            }
                        })) {
                            Text("Use profile above").tag(Optional<UUID>.none)
                            ForEach(store.scopedInventory.spools.sorted { ($0.slot != nil) && ($1.slot == nil) }) { spool in
                                Text(spoolLabel(spool)).tag(Optional(spool.id))
                            }
                        }
                    }
                    if let file, let success = model.flatMap({ store.lastSuccessful(model: $0) }) ??
                        queued.flatMap({ store.lastSuccessful(modelID: "local:\($0.file)", title: $0.title) }) ??
                        store.lastSuccessful(file.deletingPathExtension().lastPathComponent) {
                        Button("Use last successful settings") {
                            if let preset = success.preset { apply(preset) }
                        }.buttonStyle(.bordered)
                    }
                    if let file {
                        let quality = store.qualityHistory(for: model?.title ?? file.deletingPathExtension().lastPathComponent, model: model?.marketplaceIdentity)
                        if let last = quality.first, let rating = last.quality {
                            Text("Previous outcome: \(rating.rawValue) · \(last.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Export filament profile") { Task {
                        do {
                            if let custom = store.customFilaments.first(where: { $0.name == filament }) {
                                profileDocument = BackupFile(data: try JSONEncoder().encode(custom.data))
                            } else if let p = store.proxy { profileDocument = BackupFile(data: try await p.profile(kind: "filament", name: filament)) }
                            exportingProfile = profileDocument != nil
                        }
                        catch { status = error.localizedDescription }
                    } }.buttonStyle(.bordered)
                    SliceOptionsEditor(layerHeight: $layerHeight, infill: $infill, supportsOn: $supportsOn, supports: $supports)
                    DisclosureGroup("Advanced slicing") {
                        Picker("Infill pattern", selection: Binding(get: { advanced["infill_pattern"] ?? "grid" }, set: { advanced["infill_pattern"] = $0 })) {
                            ForEach(["grid", "gyroid", "cubic", "triangles", "lightning", "honeycomb", "rectilinear", "concentric"], id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Seam", selection: Binding(get: { advanced["seam_position"] ?? "aligned" }, set: { advanced["seam_position"] = $0 })) {
                            ForEach(["aligned", "nearest", "back", "random"], id: \.self) { Text($0).tag($0) }
                        }
                        ForEach(["wall_loops", "top_shell_layers", "bottom_shell_layers", "skirt_loops"], id: \.self) { key in
                            Stepper("\(key.replacingOccurrences(of: "_", with: " ")): \(advanced[key] ?? "default")",
                                    value: Binding(get: { Int(advanced[key] ?? "2") ?? 2 }, set: { advanced[key] = String($0) }), in: 0...20)
                        }
                    }
                    Button("Save as preset") { saving = true }.buttonStyle(.bordered)
                    if let inspection {
                        if inspection.plates.count > 1 {
                            PlatePicker(plates: inspection.plates, selection: $plate)
                        }
                        Toggle("Auto-arrange on the bed", isOn: $arrange)
                        if inspection.needsArrange {
                            Text("This project was laid out for the \(inspection.printerModel).")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let file {
                        Label(file.lastPathComponent, systemImage: "doc").font(.footnote).lineLimit(2)
                        if file.pathExtension.lowercased() == "stl" || file.pathExtension.lowercased() == "3mf" && !file.lastPathComponent.lowercased().contains(".gcode.") {
                            Button("Transform / duplicate") { transforming = true }.buttonStyle(.bordered)
                            Button("Validate mesh") { Task { await validate(file) } }.buttonStyle(.bordered).disabled(meshBusy)
                            Button { painting = true } label: { Label(painted == nil ? "Paint colours" : "Edit colours", systemImage: "paintbrush.pointed") }
                                .buttonStyle(.bordered)
                        }
                        Button { Task { await slice(file) } } label: {
                            Label("Slice", systemImage: "wand.and.stars").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || inspecting)
                    }
                    if !downloaded {
                        Button { picking = true } label: {
                            Label("Choose file…", systemImage: "doc.badge.plus").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let status { Card { HStack { if busy { ProgressView() }; Text(status) } } }
                if let meshReport {
                    Card(title: "Mesh validation", icon: "checkmark.seal") {
                        Text("\(meshReport.triangles) triangles")
                        if meshReport.issues.isEmpty { Text("No open, non-manifold or degenerate edges found.").foregroundStyle(.secondary) }
                        ForEach(meshReport.issues) { issue in Text("\(issue.message) (\(issue.count))").font(.footnote) }
                        if meshReport.repairable, let file {
                            Button("Remove degenerate triangles") { Task { await repair(file) } }.buttonStyle(.bordered)
                        }
                    }
                }
                if let job, !done {
                    PreviewCard(image: preview, prediction: job.prediction, weight: job.weight,
                                warnings: job.warnings ?? [])
                    if let id = store.selectedPrinter, let snapshot = store.snapshots[id], snapshot.fresh {
                        let current = snapshot.status.bed
                        Text("Current printer bed: \(current, specifier: "%.0f")°C · live reading")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    NavigationLink("Inspect layer toolpaths") { ToolpathView(job: job) }.buttonStyle(.bordered)
                    if job.prediction != nil {
                        Text("Estimated cost: \(store.estimateCost(job, mapping: mapping), format: .currency(code: Locale.current.currency?.identifier ?? "USD"))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Card(title: "Assign filaments", icon: "square.stack.3d.up.fill") {
                        MappingEditor(usage: job.filamentInfo, mapping: $mapping, trays: trays)
                        PreflightView(usage: job.filamentInfo, mapping: mapping, printer: store.activePrinter?.display ?? "Printer",
                                      plate: plate, selectedPlate: bedType, slicedPlate: job.bedType, nozzle: job.nozzleDiameter, outside: job.outside == true, file: job.title)
                        ForEach(store.scopedInventory.shortfalls(usage: job.filamentInfo, mapping: mapping)) { sp in
                            Label("\(sp.name) may run out (\(Int(sp.remainingGrams)) g left)", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.orange)
                            let backups = store.scopedInventory.backupOptions(for: sp)
                            if !backups.isEmpty {
                                Text("Loaded backups: \(backups.prefix(3).map(\.name).joined(separator: ", "))").font(.caption)
                            }
                        }
                        PrintOptionsEditor(options: $options)
                        Button { Task { await start(job) } } label: {
                            Label("Start print", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).tint(.accentGreen)
                            .disabled(!preflightOK(job))
                    }
                }
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle(downloaded ? "Print" : "Import")
        .sheet(isPresented: $saving) { PresetSheet(preset: preset) }
        .sheet(isPresented: $provenance) { NavigationStack { ProvenanceView(preset: preset, custom: store.customFilaments.first { $0.name == filament }) } }
        .fileExporter(isPresented: $exportingProfile, document: profileDocument, contentType: .json, defaultFilename: "LANtern-filament-profile") { _ in }
        .fileImporter(isPresented: $importingProfile, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let custom = try CustomFilament.parse(Data(contentsOf: url), filename: url.lastPathComponent)
                    if let i = store.customFilaments.firstIndex(where: { $0.name == custom.name }) { store.customFilaments[i] = custom }
                    else { store.customFilaments.append(custom) }
                    filament = custom.name
                } catch { status = error.localizedDescription }
            }
        }
        .sheet(isPresented: $transforming) {
            if let file { TransformView(file: file) { data in
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("lantern-\(UUID().uuidString).3mf")
                do { try data.write(to: url); self.file = url; job = nil; inspection = nil; inspected = nil; if let model = localModel { try store.saveRevision(model, data: data, name: "Transform") } }
                catch { status = error.localizedDescription }
            } }
        }
        .sheet(isPresented: $painting) {
            if let file {
                PaintView(file: file, data: painted, palette: $palette) { data, count in
                    painted = data; paintCount = count; job = nil
                    if let model = localModel { try? store.saveRevision(model, data: data, name: "Paint") }
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                file = url
                job = nil; status = nil
                member = ""; inspection = nil; inspected = nil
                painted = nil; paintCount = 1
            }
        }
        .confirmationDialog("Which file?", isPresented: Binding(get: { !zipNames.isEmpty }, set: { if !$0 { zipNames = [] } }),
                            titleVisibility: .visible) {
            ForEach(zipNames, id: \.self) { member in
                Button(member) {
                    self.member = member
                    Task { await inspect() }
                }
            }
        }
        .task(id: file) { await inspect() }
        .task { await loadProfiles() }
        .onAppear { if let queued { plate = queued.plate } }
        .onChange(of: store.selectedPrinter) { job = nil; status = nil; inspected = nil; inspection = nil; profiles = []; Task { await loadProfiles() } }
        .onChange(of: sliceSettings) {
            if job != nil { job = nil; status = nil }
        }
    }

    var hasDuplicateSlots: Bool {
        let real = mapping.filter { $0 != PrinterCommand.externalSpool }
        return Set(real).count != real.count
    }

    var localModel: LocalModel? { file.flatMap { url in store.models.first { store.modelURL($0) == url } } }

    func validate(_ url: URL) async {
        guard let proxy = store.proxy else { return }; meshBusy = true; defer { meshBusy = false }
        do { meshReport = try await proxy.validateMesh(name: url.lastPathComponent, data: read(url)) }
        catch { status = error.localizedDescription }
    }

    func repair(_ url: URL) async {
        guard let proxy = store.proxy else { return }
        let model = localModel
        do {
            let data = try await proxy.repairMesh(name: url.lastPathComponent, data: read(url))
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("repaired-\(url.lastPathComponent)")
            try data.write(to: target); file = target; meshReport = nil; job = nil
            if let model { try store.saveRevision(model, data: data, name: "Mesh repair") }
        } catch { status = error.localizedDescription }
    }

    func preflightOK(_ job: SliceJob) -> Bool {
        !PreflightCheck.checks(status: store.status, connected: store.connected, fresh: store.selectedPrinter.flatMap { store.snapshots[$0]?.fresh } == true,
                               plate: plate, selectedPlate: bedType, slicedPlate: job.bedType, nozzle: job.nozzleDiameter, outside: job.outside == true,
                               usage: job.filamentInfo, mapping: mapping, inventory: store.scopedInventory).contains(where: \.blocking) &&
        !MappingSafety.blocking(MappingSafety.issues(job.filamentInfo, mapping: mapping, status: store.status))
    }

    func spoolLabel(_ spool: Spool) -> String {
        "\(spool.name) · \(spool.material)\(spool.slot != nil ? " · loaded" : "")"
    }

    var profileSuffix: String {
        let machine = store.activePrinter?.machine ?? ""
        if machine.contains("A1 mini") { return "A1M" }
        if machine.contains("A1") { return "A1" }
        if machine.contains("P1S") { return "P1S" }
        if machine.contains("P1P") { return "P1P" }
        return "X1C"
    }

    func apply(_ p: PrintPreset) {
        material = p.material; filament = p.filament; layerHeight = p.layerHeight; infill = p.infill
        supportsOn = p.supportsOn; supports = p.supports; bedType = p.bedType; options = p.options
        advanced = p.advanced
    }

    func loadProfiles() async {
        guard let proxy = store.proxy else { return }
        do { profiles = try await proxy.profiles().filaments }
        catch where error.isCancellation {}
        catch { status = "Couldn't load filament profiles: \(error.localizedDescription)" }
    }

    func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    /// Reads the plates so one can be chosen before slicing. Slicing still works if this fails.
    func inspect() async {
        // `.task` runs again when the view reappears; don't reset choices or discard a finished slice.
        guard let file, let proxy = store.proxy, inspected != "\(file.path)|\(member)" else { return }
        inspection = nil; plate = 1; arrange = false
        inspecting = true
        defer { inspecting = false }
        do {
            let reply = try await proxy.inspect(name: file.lastPathComponent, data: try read(file), member: member)
            inspected = "\(file.path)|\(member)"
            guard !reply.plates.isEmpty else { return }
            inspection = reply
            if let queued { plate = reply.plates.contains(where: { $0.index == queued.plate }) ? queued.plate : reply.plates[0].index }
            else { plate = reply.plates[0].index }
            arrange = reply.needsArrange
        } catch let ProxyClient.ProxyError.chooseFile(names) {
            zipNames = names
        } catch where error.isCancellation {
        } catch {
            status = "Couldn't read the plates: \(error.localizedDescription)"
        }
    }

    func slice(_ url: URL) async {
        guard let proxy = store.proxy else { return }
        let printer = store.selectedPrinter
        let ip = store.printerIP
        done = false; job = nil; preview = nil; busy = true
        defer { busy = false }
        do {
            let data = try painted ?? read(url)
            name = url.lastPathComponent
            status = "Uploading and slicing…"
            let opts = ProxyClient.SliceOptions(layerHeight: layerHeight > 0 ? layerHeight : nil,
                                                infill: infill > 0 ? Int(infill) : nil,
                                                supports: supportsOn ? supports : nil,
                                                bedType: bedType,
                                                colors: paintCount > 1 ? palette.prefix(paintCount).map { "#\($0)" } : nil,
                                                machine: store.activePrinter?.machine, advanced: advanced.isEmpty ? nil : advanced,
                                                customFilament: store.customFilaments.first(where: { $0.name == filament })?.data)
            var j = try await proxy.importFile(name: painted == nil ? name : "painted.3mf", data: data,
                                               filaments: (0..<max(1, paintCount)).map { _ in filament },
                                               options: opts, title: model?.title ?? "", member: member,
                                               plate: plate, arrange: arrange || painted != nil)
            while !["done", "failed"].contains(j.state) {
                try await Task.sleep(for: .seconds(2))
                j = try await proxy.job(j.id)
            }
            guard printer == store.selectedPrinter, ip == store.printerIP else { return }
            if j.state == "failed" { status = j.error ?? "Slicing failed"; return }
            preview = try? await proxy.jobPreview(j.id)
            job = j
            store.rememberSlice(j)
            mapping = FilamentMapper.suggest(needed: j.filamentInfo, trays: trays)
            if mapping.isEmpty { mapping = [trays.first?.id ?? PrinterCommand.externalSpool] }
            if let selectedSpool, let spool = store.scopedInventory.spools.first(where: { $0.id == selectedSpool }),
               let slot = spool.slot, let i = j.filamentInfo.firstIndex(where: { $0.type == spool.material }),
               mapping.indices.contains(i) { mapping[i] = slot }
            status = "Sliced \(member.isEmpty ? name : member)"
        } catch let ProxyClient.ProxyError.chooseFile(names) {
            status = nil
            zipNames = names
        } catch {
            status = error.localizedDescription
        }
    }

    func start(_ job: SliceJob) async {
        guard let proxy = store.proxy, let printer = store.selectedPrinter else { return }
        if let queued, queued.printerID != printer { status = "This queued job belongs to another printer."; return }
        if !preflightOK(job) { status = "Resolve the preflight blockers before starting."; return }
        if !store.connected || !store.hasPrinterStatus { status = "Wait for a fresh printer status before starting."; return }
        let ip = store.printerIP, code = store.accessCode
        busy = true
        defer { busy = false }
        do {
            status = "Uploading to printer…"
            let up = try await proxy.upload(jobId: job.id, printerIP: ip, accessCode: code)
            guard printer == store.selectedPrinter, ip == store.printerIP else { status = "Printer changed; review the file again before starting."; return }
            guard preflightOK(job) else { status = "Printer status changed during upload; review preflight before starting."; return }
            var record = PrintRecord(title: job.title, source: model?.provider ?? "import", sdPath: up.remoteName,
                                     md5: up.md5, thumbnail: model?.thumbnail, filaments: job.filamentInfo, plate: job.plate)
            record.preset = preset
            record.modelID = model?.marketplaceIdentity ?? queued.map { "local:\($0.file)" } ??
                file.flatMap { url in store.models.first(where: { store.modelURL($0) == url }).map { "local:\($0.id.uuidString)" } }
            record.estimatedSeconds = job.prediction.flatMap { $0 > 0 ? $0 : nil }
            guard store.launch(record, mapping: mapping, options: options) else {
                status = store.lastError ?? "Unable to send the print request"
                return
            }
            if let queued { store.removeQueue(queued.id) }
            status = "Print request sent. Check the Printer tab to confirm it started."
            done = true
        } catch {
            status = error.localizedDescription
        }
    }
}
